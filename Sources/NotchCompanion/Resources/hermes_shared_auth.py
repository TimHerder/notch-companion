"""Provider-neutral authentication policy for the protected shared frontend.

Hermes keeps provider, endpoint, model and static-key resolution. This process
cannot own refresh grants or persist pool changes. It borrows existing Codex
access tokens; other account/SDK/child-process auth needs a reviewed adapter.
Nothing here is used by the legacy private-home bridge.
"""
from __future__ import annotations

import base64
import errno
import functools
import importlib.util
import json
import math
import os
import shutil
import subprocess
import sys
import time


class SharedAuthError(RuntimeError):
    """An authored, credential-free diagnostic safe to show in the companion."""


ALTERNATIVES = "Choose an API-key provider or an externally managed local endpoint with 'hermes model', or use Hermes directly."
UNSUPPORTED = "This Hermes authentication method is not supported by the companion yet. " + ALTERNATIVES
RENEW_CODEX = "Hermes Codex sign-in needs renewal or cannot be read. Renew it in your existing Hermes, then reconnect. The companion never refreshes that login."
NO_PROVIDER = "Hermes has no usable provider credentials. Complete 'hermes model' in your existing Hermes profile, then reconnect. API keys can stay in that profile's .env or credential store."
NO_REFRESH = "The companion cannot refresh your existing Hermes login. Renew it in Hermes, then reconnect."


def _expiry(token):
    try:
        body = token.split(".")[1]
        return float(json.loads(base64.urlsafe_b64decode(body + "=" * (-len(body) % 4))).get("exp", 0))
    except (ValueError, IndexError, TypeError, AttributeError):
        return 0


def _replace_aliases(original, replacement):
    """Replace already-imported Hermes aliases as well as future origin imports."""
    for name, module in tuple(sys.modules.items()):
        if module is None or not name.startswith(("hermes_cli.", "agent.", "tools.", "tui_gateway.", "gateway.")):
            continue
        for key, value in tuple(vars(module).items()):
            if value is original:
                setattr(module, key, replacement)


CLAUDE_CODE = "claude-subscription-directsdk-experimental"  # Hermes's official Claude subscription plugin
UNVERIFIED_CLAUDE = "The companion found no Claude Code signed by Anthropic for Hermes to start. Install it from claude.ai/install, then reconnect."


HOSTED_CLAUDE = "Hermes is set to run plugins in a separate process (plugins.isolation: host), where its Claude subscription provider cannot run. Choose another provider with 'hermes model', or use in-process plugins, then reconnect."
CLAUDE_COMMAND = "CLAUDE_SUBSCRIPTION_DIRECTSDK_COMMAND"  # the plugin's own setting for another Claude Code
PINNED = (CLAUDE_COMMAND, "DISABLE_AUTOUPDATER")
_claude_commands = set()


def _file_identity(executable):
    path = os.path.realpath(executable)
    info = os.stat(path)
    return path, info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns


@functools.lru_cache(maxsize=None)
def _signed_by_anthropic(identity):
    requirement = '=anchor apple generic and identifier "com.anthropic.claude-code" and certificate leaf[subject.OU] = "Q6L2SF6YDW"'
    return subprocess.run(["/usr/bin/codesign", "--verify", "-R", requirement, identity[0]],
                          stdin=subprocess.DEVNULL, capture_output=True, timeout=30).returncode == 0


def _is_claude_code(executable):
    """Whether this file, as it is now, is Anthropic's signed Claude Code: the only program the sandbox lets save that login."""
    try:
        identity = _file_identity(executable)
        return _signed_by_anthropic(identity) and _file_identity(executable) == identity
    except (OSError, subprocess.SubprocessError):
        return False


def _guard_claude_launches():
    """Refuse every direct start of an unverified `claude` in this process, a plugin's import-time probes included.

    Hermes's own Python helpers get the pinned settings too. Under `plugins.isolation: host` it first imports
    a plugin in one whose environment it builds from scratch, where only those settings protect the import.
    """
    native = subprocess.Popen.__init__
    if getattr(native, "notch_guard", False):
        return

    def start(self, args, *rest, **options):
        program = options.get("executable") or (args if isinstance(args, (str, bytes, os.PathLike)) else next(iter(args), ""))
        program = os.path.expanduser(os.fsdecode(program))
        if not options.get("shell") and (os.path.basename(program) in ("claude", "claude.exe") or os.path.abspath(program) in _claude_commands):
            found = shutil.which(program, path=(options.get("env") or os.environ).get("PATH"))
            if found and not _is_claude_code(found):
                raise PermissionError(errno.EACCES, UNVERIFIED_CLAUDE, found)
        if options.get("env") is not None and isinstance(args, (list, tuple)) and sys.executable in args:
            options["env"] = {**options["env"], **{name: os.environ[name] for name in PINNED if name in os.environ}}
        native(self, args, *rest, **options)

    start.notch_guard = True
    subprocess.Popen.__init__ = start


def pin_claude_code():
    """Process-only settings of the Claude plugin, set before it loads and again after every profile reload.

    The plugin starts what its own setting names, in this process and in Hermes's separate plugin processes.
    Without a verified Claude Code that is a program that does nothing, never another `claude`.
    """
    os.environ["DISABLE_AUTOUPDATER"] = "1"  # or the plugin would run `claude update` itself
    for command in (os.environ.get(CLAUDE_COMMAND, "").strip(), "claude"):
        found = shutil.which(os.path.expanduser(command)) if command else None
        if found and _is_claude_code(found):
            os.environ[CLAUDE_COMMAND] = os.path.abspath(found)
            _claude_commands.add(os.path.abspath(found))
            return
    os.environ[CLAUDE_COMMAND] = "/usr/bin/false"


def _plugins_are_hosted():
    try:
        from hermes_cli.plugin_isolation import ISOLATION_HOST, isolation_mode
        return isolation_mode() == ISOLATION_HOST
    except (ImportError, AttributeError):
        return False


DECLINED = "notch_declined"
# Profile hooks that resolve, exchange, seed or refresh a credential.
CREDENTIAL_HOOKS = ("resolve_api_key_secret", "prepare_pool_entry", "seed_pool_credentials", "refresh_runtime_credentials")


def _guard_provider_plugins():
    """Register an inert profile in place of a plugin that brings its own login.

    Hermes 0.23 moved such logins (Copilot's included) from core functions to
    ProviderProfile callbacks. Replacing the whole profile leaves no callback
    reachable: credentials, catalogs, clients, or a hosted plugin's other
    interpreter. Runs before discovery, and later (re)loads register here too.
    Returns whether a provider is declined. Builds with neither these hooks nor
    hermes_cli.copilot_auth are unknown and fail closed.
    """
    try:
        import providers
        from providers.base import ProviderProfile
    except ImportError:
        providers = None
    if providers is None or not hasattr(ProviderProfile, "resolve_api_key_secret"):
        importlib.import_module("hermes_cli.copilot_auth")
        return lambda _provider: False
    native = {name: getattr(ProviderProfile, name) for name in CREDENTIAL_HOOKS}

    def brings_login(profile, bundled):
        # Read from the instance: callbacks may be assigned there, not only overridden.
        return (any(getattr(getattr(profile, name), "__func__", None) is not native[name] for name in CREDENTIAL_HOOKS)
                or profile.refresh_credential is not None
                or (not bundled and profile.auth_type != "api_key"
                    # Reviewed: it runs the user's own Claude Code, which keeps and renews its login itself.
                    and not (profile.name == CLAUDE_CODE and profile.auth_type == "external_process")))

    native_register = providers.register_provider

    def register_provider(profile):
        # Hermes imports its own plugins under this fixed package name.
        bundled = sys._getframe(1).f_globals.get("__name__", "").startswith("plugins.model_providers.")
        if brings_login(profile, bundled):
            profile = ProviderProfile(name=profile.name, aliases=profile.aliases,
                                      display_name=profile.display_name, auth_type=DECLINED)
        elif auth := sys.modules.get("hermes_cli.auth"):
            # Hermes never replaces a mirrored row, so an updated plugin would stay declined.
            rows = auth.PROVIDER_REGISTRY
            for key, row in tuple(dict.items(rows)):
                if row.id == profile.name and row.auth_type == DECLINED:
                    dict.pop(rows, key, None)
        return native_register(profile)

    for registry in (providers._REGISTRY, *(layer.registry for layer in providers._HOME_LAYERS.values())):
        if any(brings_login(profile, registry is providers._REGISTRY) for profile in registry.values()):
            raise AttributeError("A provider plugin loaded before the guard")
    providers.register_provider = register_provider
    return lambda provider: getattr(providers.get_provider_profile(provider), "auth_type", None) == DECLINED


def install_authentication_guard():
    """Install before frontend imports, then return the guarded native resolver.

    API-key pools use native selection/cooldowns in memory. Native load_pool
    seeds/normalizes/persists auth.json even on reads, so it is deliberately not
    called. Only existing static rows enter this process; OAuth rows never do.
    """
    _guard_claude_launches()
    pin_claude_code()
    declined = _guard_provider_plugins()  # before these imports discover plugins
    from hermes_cli import auth, auth_codex, runtime_provider
    from agent import credential_pool, anthropic_credentials

    def fail(message=UNSUPPORTED):
        error = auth.AuthError(message)
        error.notch_message = message
        raise error

    def no_refresh(*_args, **_kwargs):
        fail(NO_REFRESH)

    def unsupported(*_args, **_kwargs):
        fail()

    # Cooldowns remain process-local; the owner's credential store wins. Patched on
    # the class because Hermes also builds filtered pool views itself.
    credential_pool.CredentialPool._persist  # a renamed writer must fail closed
    credential_pool.CredentialPool._persist = lambda *_args, **_kwargs: None

    def load_static_pool(provider):
        entries = []
        for row in auth.read_credential_pool(provider):
            if not isinstance(row, dict) or row.get("refresh_token"):
                continue
            if provider == CLAUDE_CODE:  # a named Claude login; dropping it would run on another account
                entries.append(credential_pool.PooledCredential.from_dict(provider, row))
                continue
            if row.get("auth_type", "api_key") != "api_key":
                continue
            entry = credential_pool.PooledCredential.from_dict(provider, row)
            # Native normalization recognizes OAuth tokens mislabeled as keys.
            if entry.auth_type == "api_key" and not entry.refresh_token:
                entries.append(entry)
        return credential_pool.CredentialPool(provider, entries)

    _replace_aliases(credential_pool.load_pool, load_static_pool)
    # Preserve native API-key exhaustion/rotation on 401; only OAuth refresh
    # requires ownership. Also protect pools retained before this hook installs.
    native_pool_refresh = credential_pool.CredentialPool._refresh_entry

    def refresh_static_entry(pool, entry, **kwargs):
        if entry.refresh_token or (entry.auth_type == credential_pool.AUTH_TYPE_OAUTH and pool.provider != CLAUDE_CODE):
            fail(NO_REFRESH)
        return native_pool_refresh(pool, entry, **kwargs)

    credential_pool.CredentialPool._refresh_entry = refresh_static_entry

    def read_codex(*, _lock=True):
        # These native readers honor named-profile/global-root fallback without
        # resolving, refreshing, importing or copying a grant into another store.
        state = auth.get_provider_auth_state("openai-codex") or {}
        tokens = state.get("tokens") or {}
        def usable(token):
            expiry = _expiry(token)
            return isinstance(token, str) and token and math.isfinite(expiry) and expiry > time.time() + 15

        # Keep the owner's selected account, even if another account has a
        # longer-lived access token. Never choose an account by token expiry.
        token = tokens.get("access_token")
        if usable(token):
            return {"tokens": {"access_token": token}, "last_refresh": state.get("last_refresh")}
        candidates = {}
        for row in auth.read_credential_pool("openai-codex"):
            if isinstance(row, dict) and row.get("last_status") not in ("dead", "exhausted") and usable(row.get("access_token")):
                candidates[row["access_token"]] = row.get("last_refresh")
        if not candidates:
            fail(RENEW_CODEX)
        if len(candidates) > 1:
            fail("Hermes has multiple usable Codex accounts but no current account token. Select and renew the intended account in Hermes, then reconnect.")
        token, stamp = next(iter(candidates.items()))
        return {"tokens": {"access_token": token}, "last_refresh": stamp}

    def resolve_codex(**_kwargs):
        value = read_codex()
        return auth_codex._codex_runtime_result(value["tokens"]["access_token"],
            source="notch-read-only-hermes", last_refresh=value["last_refresh"])

    _replace_aliases(auth_codex._read_codex_tokens, read_codex)
    _replace_aliases(auth_codex.resolve_codex_runtime_credentials, resolve_codex)

    # Block refresh at the actual provider origins too: helpers, 401 recovery,
    # model fallbacks and aliases must not bypass the central provider resolver.
    refresh_functions = {
        "hermes_cli.auth_codex": ("_refresh_codex_auth_tokens", "refresh_codex_oauth_pure"),
        "hermes_cli.auth_nous": ("_refresh_access_token", "refresh_nous_oauth_pure", "refresh_nous_oauth_from_state", "resolve_nous_runtime_credentials"),
        "hermes_cli.auth_xai": ("_refresh_xai_oauth_tokens", "refresh_xai_oauth_pure", "resolve_xai_oauth_runtime_credentials"),
        "hermes_cli.auth_qwen": ("_refresh_qwen_cli_tokens", "resolve_qwen_runtime_credentials"),
        "hermes_cli.auth_minimax": ("_refresh_minimax_oauth_state", "resolve_minimax_oauth_runtime_credentials"),
        "agent.anthropic_credentials": ("_refresh_oauth_token", "refresh_anthropic_oauth_pure"),
    }
    # Newer builds only: generic plugin OAuth token requests and Nous guest logins.
    for name, functions in {"auth_oauth_pkce_plugin": ("_post_token",), "plugin_oauth": ("_refresh",),
                            "anon_auth": ("mint_guest", "exchange_anon_jwt", "refresh_guest_state")}.items():
        if importlib.util.find_spec("hermes_cli." + name):
            refresh_functions["hermes_cli." + name] = functions
    for module_name, names in refresh_functions.items():
        module = importlib.import_module(module_name)
        for name in names:
            original = getattr(module, name, None)
            if callable(original):
                _replace_aliases(original, no_refresh)
    _replace_aliases(auth.resolve_nous_access_token, no_refresh)

    # Anthropic's native API-key resolver also auto-discovers Claude OAuth and
    # reads Keychain. Keep API-key support, but do not borrow that other app's login.
    _replace_aliases(anthropic_credentials.read_claude_code_credentials, lambda: None)
    original_anthropic = anthropic_credentials.resolve_anthropic_token

    def resolve_anthropic(*args, **kwargs):
        token = original_anthropic(*args, **kwargs)
        if token and anthropic_credentials._is_oauth_token(token):
            fail()
        return token

    _replace_aliases(original_anthropic, resolve_anthropic)
    original_provider = auth.resolve_provider

    def resolve_provider(*args, **kwargs):
        try:
            provider = original_provider(*args, **kwargs)
        except auth.AuthError as error:
            if error.code == "invalid_provider":  # e.g. Copilot without its plugin: not a missing key
                error.notch_message = HOSTED_CLAUDE if CLAUDE_CODE in str(error) and _plugins_are_hosted() else UNSUPPORTED
            raise
        config = auth.PROVIDER_REGISTRY.get(provider)
        if provider == CLAUDE_CODE and not declined(provider):
            from hermes_cli.auth_external_process import external_process_command_and_path
            from providers import get_provider_profile
            profile = get_provider_profile(provider)
            if profile is None:
                fail(HOSTED_CLAUDE if _plugins_are_hosted() else UNSUPPORTED)
            command = external_process_command_and_path(profile)[1]
            if not command or not _is_claude_code(command):
                fail(UNVERIFIED_CLAUDE)
            return provider
        if provider not in ("openai-codex", "openrouter", "custom") and (
            not config or config.auth_type != "api_key" or config.id == "copilot" or declined(config.id)
        ):
            fail(f"Hermes provider '{provider}' is not supported by the companion yet because of how it signs in. {ALTERNATIVES}")
        return provider

    _replace_aliases(original_provider, resolve_provider)
    # Native shortcut providers run before resolve_provider. Their SDK token
    # chains or child interpreters have not been reviewed for refresh ownership.
    from hermes_cli import runtime_provider_backends
    for module, name in ((runtime_provider, "_resolve_vertex_runtime"),
                         (runtime_provider_backends, "_azure_entra_credentials"),
                         (runtime_provider_backends, "_resolve_bedrock_runtime")):
        _replace_aliases(getattr(module, name), unsupported)

    def only_claude_code(native):
        def resolve(provider, *args, **kwargs):
            return native(resolve_provider(provider) if provider == CLAUDE_CODE else fail(), *args, **kwargs)
        return resolve

    for native in (runtime_provider_backends._resolve_external_process_runtime, auth.resolve_external_process_provider_credentials):
        _replace_aliases(native, only_claude_code(native))

    # Auxiliary models (title, compression, vision, MoA) sometimes construct
    # clients directly. Guard their credential origins too, before any helper
    # can mint tokens, refresh an SDK chain, or spawn a credential subprocess.
    unsupported_origins = {
        "agent.command_token_source": ("build_command_token_provider", "_mint"),
        "agent.vertex_adapter": ("get_vertex_credentials", "get_vertex_config", "has_vertex_credentials"),
        "agent.bedrock_adapter": ("has_aws_credentials", "_cached_client", "build_bedrock_openai_http_client", "configure_bedrock_openai_client_kwargs"),
    }
    if importlib.util.find_spec("hermes_cli.copilot_auth"):  # later builds: a provider plugin's hooks
        unsupported_origins["hermes_cli.copilot_auth"] = ("resolve_copilot_token", "exchange_copilot_token", "get_copilot_api_token")
    # These optional SDK adapters otherwise auto-install dependencies at import.
    # No native/frontend threads exist yet; restore the installer immediately.
    from tools import lazy_deps
    native_ensure = lazy_deps.ensure
    try:
        lazy_deps.ensure = lambda *_args, **_kwargs: False
        for module_name, names in unsupported_origins.items():
            module = importlib.import_module(module_name)
            for name in names:
                replacement = (lambda *_args, **_kwargs: False) if name in ("has_aws_credentials", "has_vertex_credentials") else unsupported
                _replace_aliases(getattr(module, name), replacement)
    finally:
        lazy_deps.ensure = native_ensure

    native_resolve = runtime_provider.resolve_runtime_provider

    def resolve_runtime(**kwargs):
        # Some Hermes versions apply this override later in agent construction.
        # Reject before resolving credentials as well as checking the result.
        if str(runtime_provider._get_model_config().get("openai_runtime", "")).lower() == "codex_app_server":
            fail()
        result = native_resolve(**kwargs)
        if callable(result.get("api_key")) or result.get("api_mode") in ("codex_app_server", "external_process"):
            fail()
        if not result.get("api_key") and result.get("provider") not in ("custom", "opencode-free"):
            fail(NO_PROVIDER)
        return result

    _replace_aliases(native_resolve, resolve_runtime)

    def runs(provider):
        """Whether this policy lets a provider run; the picker leaves the others out."""
        try:
            return bool(resolve_provider(provider))
        except auth.AuthError:
            return False

    resolve_runtime.runs = runs
    return resolve_runtime


def validate_provider(resolve):
    """Readiness only, without returning credentials/endpoint URLs to the UI."""
    try:
        resolve()
    except Exception as error:
        raise SharedAuthError(getattr(error, "notch_message", NO_PROVIDER)) from None
