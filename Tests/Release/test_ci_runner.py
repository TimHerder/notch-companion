"""Offline allocation evidence, retry limits and source identity."""

import copy
import importlib.util
import io
import os
from pathlib import Path
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location("ci_runner", Path(__file__).resolve().parents[2] / "scripts/ci-runner.py")
ci = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(ci)
REPO = "TimHerder/notch-companion"


class RunnerRecoveryTests(unittest.TestCase):
    def setUp(self):
        self.addCleanup(patch.stopall)
        patch("sys.stdout", new=io.StringIO()).start()
        patch.dict(os.environ, {"GITHUB_STEP_SUMMARY": ""}).start()
        self.run = {"id": 123, "run_attempt": 1, "status": "completed", "conclusion": "cancelled",
                    "name": "CI", "path": ".github/workflows/ci.yml", "head_sha": "a" * 40,
                    "head_repository": {"full_name": REPO}, "event": "pull_request",
                    "pull_requests": [{"number": 3}], "head_branch": "feature"}
        self.event = {"workflow_run": copy.deepcopy(self.run)}
        self.pr = {"state": "open", "author_association": "OWNER",
                   "head": {"sha": "a" * 40, "repo": {"full_name": REPO}},
                   "base": {"ref": "main", "repo": {"full_name": REPO}}}
        self.failed = {"id": 100, "name": "Offline tests", "status": "completed", "conclusion": "cancelled",
                       "labels": [ci.RUNNER], "steps": [], "runner_id": 0, "runner_name": "",
                       "check_run_url": f"https://api.github.com/repos/{REPO}/check-runs/200"}
        self.passed = {"id": 101, "name": "App build", "conclusion": "success"}
        self.publish = {"id": 102, "name": "Publish release", "conclusion": "skipped"}
        self.jobs = [self.passed, self.failed, self.publish]
        self.annotations = [{"annotation_level": "failure", "message": ci.ALLOCATION_ERROR}]
        self.posts = []
        self.api = patch.object(ci, "api", side_effect=self.respond).start()

    def respond(self, path, *, pages=False, method="GET"):
        if method == "POST":
            self.posts.append(path)
            return None
        if "/attempts/" in path:
            self.assertTrue(pages)
            self.assertIn(f"/attempts/{self.run['run_attempt']}/", path)
            # Exercise pagination, including an empty page.
            return [{"jobs": []}, {"jobs": self.jobs}]
        if "/annotations" in path:
            self.assertTrue(pages)
            return [[], self.annotations]
        if "/pulls/" in path:
            return self.pr
        self.assertEqual(path, f"repos/{REPO}/actions/runs/123")
        return self.run

    def recover(self, attempt=1):
        self.run["run_attempt"] = self.event["workflow_run"]["run_attempt"] = attempt
        ci.recover(REPO, self.event)

    def test_one_unallocated_job_is_rerun_alone(self):
        self.recover()
        self.assertEqual(self.posts, [f"repos/{REPO}/actions/jobs/100/rerun"])

    def test_two_unallocated_jobs_rerun_the_whole_run(self):
        self.jobs = [self.failed, {**self.failed, "id": 101, "name": "App build"}, self.publish]
        self.recover()
        self.assertEqual(self.posts, [f"repos/{REPO}/actions/runs/123/rerun"])

    def test_a_main_push_never_keeps_an_old_version_plan(self):
        # App build plans the version. Another release can land before a retry gets its turn.
        self.run.update(event="push", head_branch="main", pull_requests=[])
        self.recover()
        self.assertEqual(self.posts, [f"repos/{REPO}/actions/runs/123/rerun"])
        self.posts.clear()
        self.jobs = [{**self.passed, "name": "Offline tests"}, {**self.failed, "name": "App build"}, self.publish]
        self.recover()
        self.assertEqual(self.posts, [f"repos/{REPO}/actions/jobs/100/rerun"])

    def test_retries_stop_at_the_limit(self):
        for attempt in range(1, ci.AUTOMATIC_RETRIES + 1):
            self.recover(attempt)
        self.assertEqual(len(self.posts), ci.AUTOMATIC_RETRIES)
        self.recover(ci.AUTOMATIC_RETRIES + 1)
        self.assertEqual(len(self.posts), ci.AUTOMATIC_RETRIES)

    def test_a_real_failure_is_never_retried_even_beside_an_unallocated_job(self):
        for step in ["Run the tests", "Package the checked app", "Set up job"]:
            real = {**self.failed, "id": 101, "conclusion": "failure", "runner_id": 7, "runner_name": "GitHub Actions 7",
                    "steps": [{"name": step, "conclusion": "failure"}]}
            for jobs in [[real], [real, self.failed]]:
                with self.subTest(step=step, jobs=len(jobs)):
                    self.jobs = jobs
                    self.recover()
        self.assertEqual(self.posts, [])

    def test_assigned_runner_without_steps_does_not_qualify(self):
        for changes in [{"runner_id": 42}, {"runner_name": "GitHub Actions"}, {"runner_id": None}]:
            with self.subTest(changes=changes), patch.dict(self.failed, changes):
                self.assertFalse(ci.allocation_failed(REPO, self.failed))
        self.api.assert_not_called()

    def test_manual_cancel_capacity_notice_and_unknown_error_do_not_qualify(self):
        for annotations in [[], [{"annotation_level": "notice", "message": ci.ALLOCATION_ERROR}],
                            [{"annotation_level": "failure", "message": "Cancelled by user"}]]:
            with self.subTest(annotations=annotations):
                self.annotations = annotations
                self.recover()
        self.assertEqual(self.posts, [])

    def test_stale_closed_external_or_untrusted_pr_is_not_retried(self):
        for changes in [{"state": "closed"}, {"author_association": "CONTRIBUTOR"},
                        {"head": {"sha": "b" * 40, "repo": {"full_name": REPO}}},
                        {"head": {"sha": "a" * 40, "repo": {"full_name": "other/repo"}}},
                        {"base": {"ref": "other", "repo": {"full_name": REPO}}}]:
            with self.subTest(changes=changes), patch.dict(self.pr, changes):
                self.recover()
        self.assertEqual(self.posts, [])

    def test_ineligible_or_already_retried_run_is_not_retried(self):
        for changes in [{"event": "workflow_dispatch"}, {"head_repository": {"full_name": "other/repo"}},
                        {"path": ".github/workflows/other.yml"}, {"run_attempt": 2},
                        {"status": "in_progress"}, {"conclusion": "success"},
                        {"event": "push", "head_branch": "feature"}, {"pull_requests": []}]:
            with self.subTest(changes=changes), patch.dict(self.run, changes):
                ci.recover(REPO, self.event)
        self.assertEqual(self.posts, [])

    def test_retry_race_does_not_post(self):
        calls = 0
        original = self.respond

        def changed_run(path, **kwargs):
            nonlocal calls
            if path.endswith("/runs/123"):
                calls += 1
                if calls == 2:
                    return {**self.run, "run_attempt": 2, "status": "queued"}
            return original(path, **kwargs)

        self.api.side_effect = changed_run
        self.recover()
        self.assertEqual(self.posts, [])

    def test_no_failed_job_or_foreign_annotation_url_fails_closed(self):
        for jobs in [[], [self.passed, self.publish],
                     [self.passed, {**self.failed, "check_run_url": "https://example.com/200"}]]:
            with self.subTest(jobs=jobs):
                self.jobs = jobs
                self.recover()
        self.assertEqual(self.posts, [])

    def test_api_failure_never_posts(self):
        self.api.side_effect = RuntimeError("API unavailable")
        with self.assertRaisesRegex(RuntimeError, "API unavailable"):
            self.recover()
        self.assertEqual(self.posts, [])


if __name__ == "__main__":
    unittest.main()
