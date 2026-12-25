#!/usr/bin/env python3
"""Rerun CI jobs that GitHub never gave a runner. Real failures stay failed."""

import json
import os
from pathlib import Path
import subprocess

RUNNER = "macos-26"
AUTOMATIC_RETRIES = 3
ALLOCATION_ERROR = "The job was not acquired by Runner of type hosted even after multiple attempts"


def api(path, *, pages=False, method="GET"):
    args = ["gh", "api", "--method", method, path]
    if pages:
        args += ["--paginate", "--slurp"]
    output = subprocess.check_output(args, text=True)
    return json.loads(output) if output.strip() else None


def jobs_for(repo, run_id, attempt):
    pages = api(f"repos/{repo}/actions/runs/{run_id}/attempts/{attempt}/jobs?per_page=100", pages=True)
    return [job for page in pages for job in page["jobs"]]


def allocation_failed(repo, job):
    if (job.get("status") != "completed" or job.get("conclusion") not in {"cancelled", "failure"}
            or job.get("labels") != [RUNNER] or job.get("steps") != []
            or job.get("runner_id") != 0 or job.get("runner_name") != ""):
        return False
    prefix = f"https://api.github.com/repos/{repo}/check-runs/"
    url = job.get("check_run_url", "")
    if not url.startswith(prefix) or not url[len(prefix):].isdigit():
        return False
    pages = api(f"repos/{repo}/check-runs/{url[len(prefix):]}/annotations?per_page=100", pages=True)
    # A capacity notice alone also appears on successful jobs; require the error.
    return any(item.get("annotation_level") == "failure" and item.get("message") == ALLOCATION_ERROR
               for page in pages for item in page)


def current_source(repo, run):
    if run.get("head_repository", {}).get("full_name") != repo:
        return False
    if run.get("event") == "push":
        return run.get("head_branch") == "main"
    if run.get("event") != "pull_request" or len(run.get("pull_requests", [])) != 1:
        return False
    number = run["pull_requests"][0]["number"]
    if type(number) is not int or number < 1:
        return False
    pr = api(f"repos/{repo}/pulls/{number}")
    return (pr.get("state") == "open" and pr.get("head", {}).get("sha") == run.get("head_sha")
            and pr.get("head", {}).get("repo", {}).get("full_name") == repo
            and pr.get("base", {}).get("repo", {}).get("full_name") == repo
            and pr.get("base", {}).get("ref") == "main"
            and pr.get("author_association") in {"OWNER", "MEMBER", "COLLABORATOR"})


def recover(repo, event):
    source = event["workflow_run"]
    run_id, attempt = source["id"], source["run_attempt"]
    if type(run_id) is not int or run_id < 1 or type(attempt) is not int or attempt < 1:
        raise ValueError("Invalid source run or attempt.")
    path = f"repos/{repo}/actions/runs/{run_id}"
    run = api(path)
    if (run.get("id") != run_id or run.get("run_attempt") != attempt
            or run.get("status") != "completed" or run.get("conclusion") not in {"cancelled", "failure"}
            or run.get("path") != ".github/workflows/ci.yml" or run.get("name") != "CI"
            or run.get("head_sha") != source.get("head_sha") or not current_source(repo, run)):
        report("No recovery: run is ineligible, already retried, or superseded.")
        return
    if attempt > AUTOMATIC_RETRIES:
        report(f"No recovery: {AUTOMATIC_RETRIES} automatic retries were used.")
        return
    failed = [job for job in jobs_for(repo, run_id, attempt)
              if job.get("conclusion") not in {"success", "skipped"}]
    if not failed or not all(allocation_failed(repo, job) for job in failed):
        report("No recovery: something other than runner allocation failed.")
        return
    # Refresh after inspection so duplicate events or a manual retry cannot race us.
    fresh = api(path)
    if fresh.get("run_attempt") != attempt or fresh.get("status") != "completed" or not current_source(repo, fresh):
        report("No recovery: run or source changed during inspection.")
        return
    # A single rerun keeps the other job's result. On main that must never be App build's:
    # it holds the version plan, and another release can land before the retry gets its turn.
    if len(failed) == 1 and (run["event"] != "push" or failed[0]["name"] == "App build"):
        job_id = failed[0]["id"]
        if type(job_id) is not int or job_id < 1:
            raise ValueError("Invalid job ID.")
        api(f"repos/{repo}/actions/jobs/{job_id}/rerun", method="POST")
    else:  # Also for two jobs: GitHub accepts one job rerun per attempt.
        api(f"{path}/rerun", method="POST")
    report(f"Requested retry {attempt} of {AUTOMATIC_RETRIES} for run {run_id}: "
           + ", ".join(job["name"] for job in failed) + " never got a runner.")


def report(message):
    print(message)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
            summary.write(message + "\n")


def main():
    repo = os.environ["GITHUB_REPOSITORY"]
    if (os.environ.get("GITHUB_ACTIONS") != "true" or repo != "TimHerder/notch-companion"
            or os.environ.get("GITHUB_EVENT_NAME") != "workflow_run"):
        raise ValueError("Recovery is restricted to this repository's workflow_run events.")
    recover(repo, json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text()))


if __name__ == "__main__":
    main()
