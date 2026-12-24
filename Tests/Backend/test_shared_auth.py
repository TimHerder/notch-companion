"""Offline native resolver checks using isolated profiles and invented credentials.

Set NOTCH_HERMES_INSTALL to test another supported Hermes checkout. Each case
runs in a fresh process with an empty environment/HOME, denies network/process
launches, and checks that its config, .env and auth.json stayed byte-identical.
No real user store, installed .env, or account-backed model call is used.
"""
import base64
import functools
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

RESOURCES = Path(__file__).resolve().parents[2] / "Sources/NotchCompanion/Resources"
SOURCE = Path(os.environ.get("NOTCH_HERMES_INSTALL", Path.home() / ".hermes/hermes-agent"))

CHILD = r'''
import json, os, pathlib, socket, subprocess
home = pathlib.Path(os.environ["HERMES_HOME"])
from hermes_cli.env_loader import load_hermes_dotenv
load_hermes_dotenv(hermes_home=home, load_external_secrets=False)
from hermes_shared_auth import install_authentication_guard, validate_provider, SharedAuthError

def forbidden(*args, **kwargs):
    raise AssertionError("Authentication resolution attempted network/process access")
socket.socket.connect = forbidden
socket.create_connection = forbidden
subprocess.Popen = forbidden
resolve = install_authentication_guard()
case = json.loads(os.environ["NOTCH_TEST_CASE"])
from hermes_cli import auth, auth_codex
from agent import credential_pool, anthropic_credentials
try:
    if case.get("operation") == "refresh":
        for callback in (auth.refresh_codex_oauth_pure, auth_codex._refresh_codex_auth_tokens,
                         auth.resolve_qwen_runtime_credentials, auth.resolve_xai_oauth_runtime_credentials,
                         auth.resolve_nous_runtime_credentials, auth.resolve_minimax_oauth_runtime_credentials,
                         anthropic_credentials.refresh_anthropic_oauth_pure):
            try:
                callback("fake-refresh-grant")
            except auth.AuthError as error:
                assert "cannot refresh" in str(error)
            else:
                raise AssertionError("Refresh escaped guard")
        print(json.dumps({"ok": True}))
    elif case.get("operation") == "codex_reread":
        before = auth_codex._read_codex_tokens()
        assert set(before["tokens"]) == {"access_token"}
        value = json.loads((home / "auth.json").read_text())
        value["providers"]["openai-codex"]["tokens"]["access_token"] = case["replacement"]
        (home / "auth.json").write_text(json.dumps(value))
        after = auth_codex._read_codex_tokens()
        assert before["tokens"]["access_token"] != after["tokens"]["access_token"]
        assert after["tokens"]["access_token"] == case["replacement"]
        print(json.dumps({"ok": True}))
    elif case.get("operation") == "auxiliary":
        from agent import auxiliary_client
        from agent.command_token_source import build_command_token_provider
        from agent.vertex_adapter import get_vertex_config
        from agent.bedrock_adapter import has_aws_credentials, _get_bedrock_runtime_client
        callbacks = []
        try:
            from hermes_cli.copilot_auth import resolve_copilot_token
            callbacks.append(resolve_copilot_token)
        except ImportError:
            pass  # a provider plugin now; see the "plugin" operation
        for callback in (lambda: build_command_token_provider("must-not-execute", "office"),
                         get_vertex_config, lambda: _get_bedrock_runtime_client("us-east-1"), *callbacks,
                         lambda: auth.resolve_external_process_provider_credentials("copilot-acp"),
                         lambda: auxiliary_client._named_custom_api_key({"key_cmd": "must-not-execute"}, "office", "https://office.example.test")):
            try:
                callback()
            except auth.AuthError as error:
                assert "not supported" in str(error)
            else:
                raise AssertionError("Auxiliary credentials escaped guard")
        assert has_aws_credentials() is False
        print(json.dumps({"ok": True}))
    elif case.get("operation") == "plugin":
        try:
            import providers
            from providers.base import ProviderProfile
            ProviderProfile.resolve_api_key_secret
        except (ImportError, AttributeError):
            print(json.dumps({"skip": True}))
            raise SystemExit
        def minted(*args, **kwargs):
            raise AssertionError("A provider plugin callback ran")
        hooks = ("resolve_api_key_secret", "prepare_pool_entry", "seed_pool_credentials", "refresh_runtime_credentials")
        catalogs = dict.fromkeys(("fetch_models", "create_client", "discover_models"), minted)
        def plugin(name, hooks=(), auth_type="api_key", instance=(), **fields):
            value = type("Plugin", (ProviderProfile,), {**catalogs, **dict.fromkeys(hooks, minted)})(
                name=name, aliases=(name + "-alias",), env_vars=("MINTING_TOKEN",), auth_type=auth_type,
                base_url="https://minting.example.test/v1", picker_catalog=minted, **fields)
            for hook in instance:
                setattr(value, hook, minted)
            return value
        # Registered after the guard, as installing or reloading a plugin does.
        for name in hooks:
            providers.register_provider(plugin("class-" + name.replace("_", "-"), hooks=(name,)))
            providers.register_provider(plugin("instance-" + name.replace("_", "-"), instance=(name,)))
        providers.register_provider(plugin("oauth", auth_type="oauth_external", refresh_credential=minted))
        providers.register_provider(plugin("refreshing", refresh_credential=minted))
        providers.register_provider(plugin("process", auth_type="external_process"))
        names = [prefix + name.replace("_", "-") for name in hooks for prefix in ("class-", "instance-")]
        from hermes_cli import models
        for name in (*names, "oauth", "refreshing", "process"):
            for requested in (name, name + "-alias"):
                try:
                    resolve(requested=requested)
                except auth.AuthError as error:
                    assert f"'{name}' is not supported" in error.notch_message, error.notch_message
                else:
                    raise AssertionError("A plugin login escaped the guard: " + requested)
            assert models._catalog_fetcher(name) is None and not models._profile_live_catalog(name)
        # A bundled name taken over by such a plugin, and the same name after a plain update.
        providers.register_provider(plugin("deepseek", hooks=hooks))
        try:
            resolve(requested="deepseek")
        except auth.AuthError as error:
            assert "not supported" in error.notch_message
        else:
            raise AssertionError("A replaced built-in escaped the guard")
        for name in ("static", "deepseek", "refreshing"):
            providers.register_provider(ProviderProfile(name=name, aliases=(name + "-alias",), env_vars=("DEEPSEEK_API_KEY",),
                                                        base_url="https://static.example.test/v1"))
            for requested in (name, name + "-alias"):
                assert resolve(requested=requested)["api_key"] == "offline-static-key"
        from hermes_cli import auth_oauth_pkce_plugin, plugin_oauth
        for callback in (auth_oauth_pkce_plugin._post_token, plugin_oauth._refresh):
            try:
                callback(None, None, {}, code="")
            except auth.AuthError as error:
                assert "cannot refresh" in str(error)
            else:
                raise AssertionError("Plugin OAuth refresh escaped the guard")
        print(json.dumps({"ok": True}))
    elif case.get("operation") == "claude_plugin":
        try:
            import providers
            from providers.base import ProviderProfile
            ProviderProfile.resolve_api_key_secret
        except (ImportError, AttributeError):
            print(json.dumps({"skip": True}))
            raise SystemExit
        import hermes_shared_auth as guard
        command = home / "claude"
        command.write_text("#!/bin/sh\n")
        command.chmod(0o755)
        def register(name):
            providers.register_provider(ProviderProfile(name=name, auth_type="external_process", api_mode="chat_completions",
                                                        base_url="process://" + name, process_command=str(command)))
        register(guard.CLAUDE_CODE)
        register("another-agent-cli")
        checked = []
        def signed(value):
            def check(path):
                checked.append(path)
                return value
            guard._is_claude_code = check
        signed(True)
        runtime = resolve(requested=guard.CLAUDE_CODE)
        assert runtime["provider"] == guard.CLAUDE_CODE and runtime["command"] == str(command), "Wrong launch"
        assert checked and set(checked) == {str(command)}, "The program that starts was not checked"
        assert os.environ["DISABLE_AUTOUPDATER"] == "1"
        # A login the user named in Hermes is the one that runs.
        assert runtime["api_key"] == auth.resolve_external_process_provider_credentials(guard.CLAUDE_CODE)["api_key"] == "claude-config-dir:/offline/work"
        assert [resolve.runs(name) for name in (guard.CLAUDE_CODE, "openrouter", "openai-codex", "another-agent-cli", "copilot", "nous", "missing")] \
            == [True, True, True, False, False, False, False]
        signed(False)
        assert not resolve.runs(guard.CLAUDE_CODE)
        for name, text in ((guard.CLAUDE_CODE, "no Claude Code signed by Anthropic"), ("another-agent-cli", "not supported")):
            for callback in (lambda: resolve(requested=name), lambda: auth.resolve_external_process_provider_credentials(name)):
                try:
                    callback()
                except auth.AuthError as error:
                    assert text in error.notch_message, error.notch_message
                else:
                    raise AssertionError("An unverified program would have started: " + name)
        # A refresh grant never enters.
        rows = [entry.access_token for entry in credential_pool.load_pool(guard.CLAUDE_CODE).entries()]
        assert rows == ["claude-config-dir:/offline/work"], len(rows)
        print(json.dumps({"ok": True}))
    elif case.get("operation") == "pool_rotation":
        pool = credential_pool.load_pool("deepseek")
        first = pool.select()
        assert first is not None
        assert pool.try_refresh_current() is None
        second = pool.select()
        assert second is not None and second.id != first.id
        print(json.dumps({"ok": True}))
    elif case.get("operation") == "pool":
        pool = credential_pool.load_pool("anthropic")
        assert len(pool.entries()) == 1
        entry = pool.select()
        assert entry.auth_type == "api_key" and not entry.refresh_token
        pool._persist()
        print(json.dumps({"ok": True}))
    else:
        validate_provider(resolve)
        runtime = resolve()
        # Compare secrets inside child; never emit one, even on failure.
        if "expected_key" in case:
            assert runtime["api_key"] == case["expected_key"], "Wrong credential selected"
        print(json.dumps({"provider": runtime.get("provider"), "api_mode": runtime.get("api_mode"),
                          "base_url": runtime.get("base_url"), "source": runtime.get("source")}))
except SharedAuthError as error:
    print(json.dumps({"error": str(error)}))
'''


def jwt(expiry):
    payload = base64.urlsafe_b64encode(json.dumps({"exp": expiry}).encode()).decode().rstrip("=")
    return "fake." + payload + ".signature"


class ClaudeCodeIdentityTests(unittest.TestCase):
    """Needs no installed Hermes."""

    def setUp(self):
        spec = importlib.util.spec_from_file_location("shared_auth", RESOURCES / "hermes_shared_auth.py")
        self.guard = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.guard)
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.home = Path(directory.name).resolve()

    def program(self, name, text="one"):
        path = self.home / name
        path.write_text(f"#!/bin/sh\necho {text}\n")
        path.chmod(0o755)
        return path

    def test_only_anthropics_signature_counts(self):
        self.assertFalse(self.guard._is_claude_code("/bin/cp"))
        self.assertFalse(self.guard._is_claude_code("/missing/claude"))

    def test_a_replaced_program_is_verified_again(self):
        checked = []
        def signed(identity):
            checked.append(identity)
            return "one" in Path(identity[0]).read_text()
        self.guard._signed_by_anthropic = functools.lru_cache(maxsize=None)(signed)
        claude = self.program("claude")
        self.assertTrue(self.guard._is_claude_code(claude) and self.guard._is_claude_code(claude))
        self.assertEqual(len(checked), 1, "An unchanged file is verified once")
        claude.write_text("#!/bin/sh\necho two\n")
        self.assertFalse(self.guard._is_claude_code(claude), "In place")
        claude.unlink()
        self.program("claude")
        self.assertTrue(self.guard._is_claude_code(claude))
        other = self.program("other", "two")
        claude.unlink()
        claude.symlink_to(other)
        self.assertFalse(self.guard._is_claude_code(claude), "Through its link")

    def test_updates_stay_off_and_only_a_verified_command_is_pinned(self):
        self.guard._signed_by_anthropic = lambda identity: "one" in Path(identity[0]).read_text()
        self.program("claude")
        chosen, unsigned = self.program("chosen"), self.program("unsigned", "two")
        path = {"PATH": str(self.home)}
        for environment, command in (({}, "claude"), ({"DISABLE_AUTOUPDATER": "0"}, "claude"), ({self.guard.CLAUDE_COMMAND: str(chosen)}, "chosen"),
                                     ({self.guard.CLAUDE_COMMAND: str(unsigned)}, "claude"), ({self.guard.CLAUDE_COMMAND: "/missing"}, "claude")):
            with self.subTest(environment=environment), patch.dict(os.environ, {**path, **environment}, clear=True):
                self.guard.pin_claude_code()
                self.assertEqual(os.environ["DISABLE_AUTOUPDATER"], "1")
                self.assertEqual(os.environ[self.guard.CLAUDE_COMMAND], str(self.home / command))
        with patch.dict(os.environ, {"PATH": "/nowhere"}, clear=True):
            self.guard.pin_claude_code()
            self.assertEqual(os.environ[self.guard.CLAUDE_COMMAND], "/usr/bin/false")

    def test_every_direct_start_of_claude_is_verified(self):
        self.guard._signed_by_anthropic = lambda identity: "one" in Path(identity[0]).read_text()
        claude, other = self.program("claude"), self.program("other", "two")
        native = subprocess.Popen.__init__
        self.addCleanup(setattr, subprocess.Popen, "__init__", native)
        self.guard._guard_claude_launches()
        self.guard._guard_claude_launches()  # once only
        def output(*command, **options):
            return subprocess.run(command, capture_output=True, text=True, **options).stdout.strip()
        self.assertEqual(output(str(claude)), "one")
        self.assertEqual(output("claude", env={"PATH": str(self.home) + ":/bin"}), "one")
        self.assertEqual(output(str(other)), "two", "Other programs are not this guard's concern")
        claude.write_text("#!/bin/sh\necho two\n")
        for command, options in (((str(claude),), {}), (("claude", "--version"), {"env": {"PATH": str(self.home) + ":/bin"}}), (("x",), {"executable": str(claude)})):
            with self.subTest(command=command), self.assertRaisesRegex(PermissionError, "signed by Anthropic"):
                output(*command, **options)


@unittest.skipIf(os.environ.get("NOTCH_SKIP_HERMES_TESTS") == "1", "Installed Hermes resolver checks are excluded from portable offline checks")
@unittest.skipUnless((SOURCE / "hermes_cli/runtime_provider.py").is_file(), "Requires installed Hermes native resolver")
class SharedAuthTests(unittest.TestCase):
    def run_case(self, model, *, env="", auth=None, operation=None, expected_key=None, replacement=None, config_extra=None, named_profile=False):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            home = root / "profiles/work" if named_profile else root
            home.mkdir(parents=True, exist_ok=True)
            files = {home / "config.yaml": json.dumps({"model": model, **(config_extra or {})}), home / ".env": env}
            if auth is not None:
                files[(root if named_profile else home) / "auth.json"] = json.dumps(auth)
            for path, value in files.items():
                path.write_text(value)
            case = {k: v for k, v in {"operation": operation, "expected_key": expected_key, "replacement": replacement}.items() if v is not None}
            environment = {"HOME": str(root), "HERMES_HOME": str(home), "PATH": os.defpath,
                           "PYTHONPATH": os.pathsep.join((str(SOURCE), str(RESOURCES))),
                           "PYTHONDONTWRITEBYTECODE": "1", "NOTCH_TEST_CASE": json.dumps(case)}
            result = subprocess.run([sys.executable, "-B", "-c", CHILD], cwd=home, env=environment, capture_output=True, text=True, timeout=60)
            self.assertEqual(result.returncode, 0, "Offline native auth fixture failed: " + result.stderr[-2000:])
            for path, value in files.items():
                if operation != "codex_reread" or path.name != "auth.json":
                    self.assertEqual(path.read_text(), value, "Provider resolution changed a protected file")
            return json.loads(result.stdout.strip().splitlines()[-1])

    def test_api_key_without_any_codex_login(self):
        result = self.run_case({"provider": "openrouter", "default": "test-model"}, env="OPENROUTER_API_KEY=sk-or-v1-offline-fixture\n", expected_key="sk-or-v1-offline-fixture")
        self.assertEqual(result["provider"], "openrouter")

    def test_native_auto_detects_env_provider(self):
        result = self.run_case({"provider": "auto", "default": "test-model"}, env="DEEPSEEK_API_KEY=offline-static-key\n", expected_key="offline-static-key")
        self.assertEqual(result["provider"], "deepseek")

    def test_anthropic_api_key_has_no_claude_login_requirement(self):
        result = self.run_case({"provider": "anthropic", "default": "test-model"}, env="ANTHROPIC_API_KEY=sk-ant-api03-offline-fixture\n", expected_key="sk-ant-api03-offline-fixture")
        self.assertEqual(result["provider"], "anthropic")
        self.assertEqual(result["api_mode"], "anthropic_messages")

    def test_custom_endpoint_keeps_explicit_api_key(self):
        result = self.run_case({"provider": "custom", "default": "test-model", "base_url": "https://inference.example.test/v1", "api_key": "offline-custom-key"}, expected_key="offline-custom-key")
        self.assertEqual(result["provider"], "custom")
        self.assertEqual(result["base_url"], "https://inference.example.test/v1")

    def test_named_custom_endpoint_keeps_native_key_env_and_transport(self):
        result = self.run_case({"provider": "custom:office", "default": "test-model"},
            env="HERMES_CUSTOM_OFFICE_KEY=offline-office-key\n", expected_key="offline-office-key",
            config_extra={"providers": {"office": {"base_url": "https://office.example.test/v1",
                "key_env": "HERMES_CUSTOM_OFFICE_KEY", "transport": "chat_completions"}}})
        self.assertEqual(result["provider"], "custom")
        self.assertEqual(result["base_url"], "https://office.example.test/v1")

    def test_custom_credential_command_is_not_started(self):
        result = self.run_case({"provider": "custom:office", "default": "test-model"},
            config_extra={"providers": {"office": {"base_url": "https://office.example.test/v1",
                "key_cmd": "must-not-execute"}}})
        self.assertIn("not supported", result["error"])

    def test_azure_api_key_keeps_native_endpoint(self):
        result = self.run_case({"provider": "azure-foundry", "base_url": "https://azure.example.test/v1", "default": "test-model"},
            env="AZURE_FOUNDRY_API_KEY=offline-azure-key\n", expected_key="offline-azure-key")
        self.assertEqual(result["provider"], "azure-foundry")

    def test_external_local_endpoint_does_not_need_oauth(self):
        result = self.run_case({"provider": "custom", "default": "local-test-model", "base_url": "http://127.0.0.1:11434/v1"})
        self.assertEqual(result["base_url"], "http://127.0.0.1:11434/v1")

    def test_lmstudio_without_a_key(self):
        result = self.run_case({"provider": "lmstudio", "default": "local-test-model"})
        self.assertEqual(result["provider"], "lmstudio")

    def test_stored_static_key_resolves_without_pool_writes(self):
        store = {"credential_pool": {"deepseek": [{"id": "offline", "auth_type": "api_key", "source": "manual", "access_token": "offline-deepseek-key"}]}}
        result = self.run_case({"provider": "deepseek", "default": "test-model"}, auth=store, expected_key="offline-deepseek-key")
        self.assertEqual(result["provider"], "deepseek")

    def test_missing_credentials_produces_authored_recovery(self):
        for provider in ("openrouter", "auto"):
            result = self.run_case({"provider": provider, "default": "test-model"})
            self.assertIn("hermes model", result["error"])
            self.assertNotIn("Codex", result["error"])

    def test_codex_reads_access_only_and_rereads_owner(self):
        token = jwt(time.time() + 3600)
        store = {"providers": {"openai-codex": {"tokens": {"access_token": token, "refresh_token": "must-not-be-copied"}}}}
        result = self.run_case({"provider": "openai-codex", "default": "test-model"}, auth=store, expected_key=token)
        self.assertEqual(result["provider"], "openai-codex")
        self.assertEqual(result["source"], "notch-read-only-hermes")
        self.assertTrue(self.run_case({"provider": "openai-codex"}, auth=store, operation="codex_reread", replacement=jwt(time.time() + 7200))["ok"])

    def test_codex_account_is_not_selected_by_latest_expiry(self):
        selected = jwt(time.time() + 1800)
        other = jwt(time.time() + 7200)
        store = {"providers": {"openai-codex": {"tokens": {"access_token": selected}}},
                 "credential_pool": {"openai-codex": [{"access_token": other, "auth_type": "oauth"}]}}
        result = self.run_case({"provider": "openai-codex"}, auth=store, expected_key=selected)
        self.assertEqual(result["provider"], "openai-codex")
        store["providers"] = {}
        result = self.run_case({"provider": "openai-codex"}, auth=store, expected_key=other)
        self.assertEqual(result["provider"], "openai-codex")
        store["credential_pool"]["openai-codex"].append({"access_token": selected, "auth_type": "oauth"})
        result = self.run_case({"provider": "openai-codex"}, auth=store)
        self.assertIn("multiple usable Codex accounts", result["error"])

    def test_named_profile_uses_native_root_auth_fallback(self):
        token = jwt(time.time() + 3600)
        store = {"providers": {"openai-codex": {"tokens": {"access_token": token, "refresh_token": "must-not-be-copied"}}}}
        result = self.run_case({"provider": "openai-codex", "default": "test-model"}, auth=store, expected_key=token, named_profile=True)
        self.assertEqual(result["source"], "notch-read-only-hermes")

    def test_malformed_codex_token_is_not_reported_ready(self):
        for token in ("not-a-jwt", "fake.e30.signature", jwt(float("nan")), jwt(float("inf"))):
            with self.subTest(token_kind=token.split(".")[0]):
                store = {"providers": {"openai-codex": {"tokens": {"access_token": token, "refresh_token": "must-not-be-used"}}}}
                result = self.run_case({"provider": "openai-codex"}, auth=store)
                self.assertIn("sign-in needs renewal", result["error"])

    def test_expired_codex_has_no_refresh_attempt(self):
        store = {"providers": {"openai-codex": {"tokens": {"access_token": jwt(time.time() - 60), "refresh_token": "must-not-be-used"}}}}
        result = self.run_case({"provider": "openai-codex"}, auth=store)
        self.assertIn("sign-in needs renewal", result["error"])

    def test_unreviewed_oauth_providers_fail_before_refresh(self):
        for provider in ("nous", "qwen-oauth", "xai-oauth", "minimax-oauth", "copilot", "vertex", "bedrock", "copilot-acp"):
            with self.subTest(provider=provider):
                result = self.run_case({"provider": provider, "default": "test-model"})
                self.assertIn("not supported", result["error"])

    def test_direct_refresh_functions_and_imported_aliases_are_blocked(self):
        self.assertTrue(self.run_case({"provider": "openrouter"}, operation="refresh")["ok"])

    def test_pool_excludes_refresh_grants_and_mislabeled_oauth(self):
        rows = [{"id": "static", "auth_type": "api_key", "source": "manual", "access_token": "sk-ant-api03-offline"},
                {"id": "oauth", "auth_type": "oauth", "access_token": "access", "refresh_token": "grant"},
                {"id": "mislabeled", "auth_type": "api_key", "access_token": "sk-ant-oat01-offline"}]
        self.assertTrue(self.run_case({"provider": "anthropic"}, auth={"credential_pool": {"anthropic": rows}}, operation="pool")["ok"])

    def test_auxiliary_credential_paths_cannot_refresh_or_spawn(self):
        self.assertTrue(self.run_case({"provider": "openrouter"}, operation="auxiliary")["ok"])

    def test_provider_plugins_cannot_mint_or_spawn(self):
        result = self.run_case({"provider": "openrouter"}, operation="plugin",
            env="MINTING_TOKEN=raw-offline-token\nDEEPSEEK_API_KEY=offline-static-key\n")
        if result.get("skip"):
            self.skipTest("This Hermes has no provider credential hooks")
        self.assertTrue(result["ok"])

    def test_claude_subscription_plugin_runs_only_the_signed_claude_code(self):
        rows = [{"id": "work", "auth_type": "oauth", "source": "manual", "access_token": "claude-config-dir:/offline/work"},
                {"id": "grant", "auth_type": "oauth", "access_token": "access", "refresh_token": "grant"}]
        result = self.run_case({"provider": "openrouter"}, operation="claude_plugin", env="OPENROUTER_API_KEY=sk-or-v1-offline-fixture\n",
            auth={"credential_pool": {"claude-subscription-directsdk-experimental": rows}})
        if result.get("skip"):
            self.skipTest("This Hermes has no provider plugins")
        self.assertTrue(result["ok"])

    def test_discovery_starts_no_unverified_claude(self):
        self.discover_claude_plugin(signed=False, isolation="in_process")

    def test_discovery_starts_a_verified_claude(self):
        self.discover_claude_plugin(signed=True, isolation="in_process")

    def test_hosted_extraction_starts_no_unverified_claude(self):
        self.discover_claude_plugin(signed=False, isolation="host")

    def test_hosted_extraction_starts_only_a_verified_claude(self):
        self.discover_claude_plugin(signed=True, isolation="host")

    def discover_claude_plugin(self, signed, isolation):
        """Hermes's real discovery, with cold caches, loads a plugin that probes `claude` on import and in its catalog, as the official one does."""
        name = "claude-subscription-directsdk-experimental"
        plugin = """
import json, os, shutil, subprocess, sys
from providers import register_provider
from providers.base import ProviderProfile
def probe(when):
    command = os.environ.get("CLAUDE_SUBSCRIPTION_DIRECTSDK_COMMAND")
    with open(os.path.join(os.environ["HERMES_HOME"], "seen"), "a") as seen:
        seen.write(json.dumps([when, os.getpid(), command, os.environ.get("DISABLE_AUTOUPDATER")]) + "\\n")
    # As the official plugin does; in this process also behind its back.
    in_process = "hermes_shared_auth" in sys.modules
    for program in (command or "claude", "claude", shutil.which("claude"))[:3 if in_process else 1]:
        try: subprocess.run([program, when], capture_output=True, timeout=10)
        except OSError: pass
probe("import")
class Profile(ProviderProfile):
    def create_client(self, **_): raise RuntimeError("fixture")
    def fetch_models(self, **_): probe("discover"); return ["fixture-model"]
register_provider(Profile(name="%s", auth_type="external_process", api_mode="chat_completions", base_url="process://fixture",
    process_command="claude", process_command_env_vars=("CLAUDE_SUBSCRIPTION_DIRECTSDK_COMMAND",), fallback_models=("fixture-model",)))
""" % name
        child = """
import json, os, sys
import hermes_shared_auth as guard
if sys.argv[1] == "signed": guard._signed_by_anthropic = lambda identity: True
resolve = guard.install_authentication_guard()
from hermes_cli import inventory
from hermes_cli.config import load_config_readonly
import providers
profile = providers.get_provider_profile(guard.CLAUDE_CODE)
hosted = sys.argv[2] == "host"
assert (profile is None) == hosted, "Hermes was expected to refuse the fixture's own client only in the plugin host"
if profile: profile.fetch_models()
context = inventory.load_picker_context()
for refresh in (False, True): inventory.build_model_options_payload(context, explicit_only=True, refresh=refresh)
from hermes_cli import auth
message = None
try: resolve(requested=guard.CLAUDE_CODE)
except auth.AuthError as error: message = error.notch_message
print(json.dumps({"runs": resolve.runs(guard.CLAUDE_CODE), "command": os.environ[guard.CLAUDE_COMMAND], "message": message, "pid": os.getpid()}))
"""
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            folder, tools, started = home / "plugins" / name, home / "bin", home / "started"
            folder.mkdir(parents=True)
            tools.mkdir()
            (folder / "plugin.yaml").write_text(f"name: {name}\nkind: model-provider\nversion: 0.0.1\n")
            (folder / "__init__.py").write_text(plugin)
            (home / "config.yaml").write_text(json.dumps({"model": {"provider": "openrouter", "default": "test-model"}, "plugins": {"enabled": [name], "isolation": isolation}}))
            (home / ".env").write_text("OPENROUTER_API_KEY=sk-or-v1-offline-fixture\n")
            (tools / "claude").write_text(f"#!/bin/sh\necho \"$1\" >> '{started}'\n")
            (tools / "claude").chmod(0o755)
            result = subprocess.run(["/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)(deny network*)", sys.executable, "-B", "-c", child,
                "signed" if signed else "unsigned", isolation], cwd=home, capture_output=True, text=True, timeout=60,
                env={"HOME": str(home), "HERMES_HOME": str(home), "PATH": f"{tools}:/usr/bin:/bin", "PYTHONDONTWRITEBYTECODE": "1",
                     "PYTHONPATH": os.pathsep.join((str(SOURCE), str(RESOURCES))), "HERMES_DISABLE_LAZY_INSTALLS": "1"})
            self.assertEqual(result.returncode, 0, result.stderr[-2000:])
            report = json.loads(result.stdout.strip().splitlines()[-1])
            ran = {*started.read_text().split()} if started.exists() else set()
            seen = [json.loads(line) for line in (home / "seen").read_text().splitlines()]
            command = str(tools / "claude") if signed else "/usr/bin/false"
            self.assertEqual(report["command"], command)
            # Every import and probe, the host's cold extraction included, saw both settings.
            self.assertEqual({(row[2], row[3]) for row in seen}, {(command, "1")})
            if isolation == "host":
                self.assertNotIn(report["pid"], {row[1] for row in seen}, "Nothing was imported here")
                self.assertFalse(report["runs"])
                self.assertIn("plugins.isolation: host", report["message"])
                self.assertEqual(ran, {"import"} if signed else set())
            elif signed:  # the fixture does probe, so its silence otherwise means something
                self.assertEqual(ran, {"import", "discover"})
                self.assertTrue(report["runs"])
            else:
                self.assertEqual(ran, set(), "An unverified program was started")
                self.assertFalse(report["runs"])

    def test_api_key_pool_rotates_after_401_without_writing_owner_store(self):
        rows = [{"id": name, "auth_type": "api_key", "source": "manual", "access_token": "offline-key-" + name} for name in ("first", "second")]
        self.assertTrue(self.run_case({"provider": "deepseek"}, auth={"credential_pool": {"deepseek": rows}}, operation="pool_rotation")["ok"])

    def test_azure_sdk_auth_and_codex_child_runtime_fail_closed(self):
        result = self.run_case({"provider": "azure-foundry", "auth_mode": "entra_id", "base_url": "https://azure.example.test/v1", "default": "test-model"})
        self.assertIn("not supported", result["error"])
        result = self.run_case({"provider": "openai-api", "openai_runtime": "codex_app_server", "default": "test-model"}, env="OPENAI_API_KEY=sk-offline-key\n")
        self.assertIn("not supported", result["error"])
        store = {"providers": {"openai-codex": {"tokens": {"access_token": jwt(time.time() + 3600)}}}}
        result = self.run_case({"provider": "openai-codex", "openai_runtime": "codex_app_server"}, auth=store)
        self.assertIn("not supported", result["error"])


if __name__ == "__main__":
    unittest.main()
