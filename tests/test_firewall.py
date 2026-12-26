import shutil
import subprocess
import sys

import pytest

from bis_telemetry import firewall
from bis_telemetry.firewall import CLIENT_RULE, RELAY_RULE, allow_script, inspect_firewall

PYTHON = r"C:\Python315\python.exe"


def _rule(**fields) -> str:
    return "v2.30|" + "".join(f"{name}={value}|" for name, value in fields.items())


def _ours(relay: int = 27110, client: int = 27110, app: str = PYTHON) -> dict[str, str]:
    return {
        RELAY_RULE: _rule(Action="Allow", Active="TRUE", Dir="In", Protocol=6, LPort=relay, App=app, Name="r"),
        CLIENT_RULE: _rule(Action="Allow", Active="TRUE", Dir="Out", Protocol=6, RPort=client, App=app, Name="k"),
    }


def _state(rules, relay: int = 27110, client: int = 27110):
    return inspect_firewall(relay, client, program=PYTHON, rules=rules)


def test_state_follows_ports_and_program() -> None:
    assert _state({}).rules == "missing"
    assert _state(_ours()).rules == "ready"
    assert _state(_ours(app=PYTHON.upper())).rules == "ready"
    assert _state(_ours(), relay=27111).rules == "outdated"
    assert _state(_ours(), client=27200).rules == "outdated"
    assert _state(_ours(app=r"C:\Python311\python.exe")).rules == "outdated"
    half = _ours()
    del half[CLIENT_RULE]
    assert _state(half).rules == "outdated"
    disabled = {name: rule.replace("Active=TRUE", "Active=FALSE") for name, rule in _ours().items()}
    assert _state(disabled).rules == "outdated"


def test_only_rules_blocking_the_relay_are_reported() -> None:
    block = {"Action": "Block", "Active": "TRUE", "Dir": "In", "Protocol": 6, "App": PYTHON}
    rules = {
        "tcp": _rule(**block),
        "udp": _rule(**{**block, "Protocol": 17}),
        "off": _rule(**{**block, "Active": "FALSE"}),
        "out": _rule(**{**block, "Dir": "Out"}),
        "allow": _rule(**{**block, "Action": "Allow"}),
        "other program": _rule(**{**block, "App": r"C:\other.exe"}),
        "other port": _rule(**block, LPort=80),
    }
    assert _state({**rules, **_ours()}).blocking == ("tcp",)
    assert "blokuje" in _state({**rules, **_ours()}).summary()
    assert "blokuje" not in _state(_ours()).summary()


def test_script_quotes_the_path_and_touches_only_named_rules() -> None:
    script = allow_script(27111, 27200, r"C:\O'Brien\python.exe", ["{GUID}"])
    assert r"-Program 'C:\O''Brien\python.exe'" in script
    assert "-LocalPort 27111" in script and "-RemotePort 27200" in script
    assert "{ '{GUID}' -contains $_.Name } | Disable-NetFirewallRule" in script
    assert "Disable-NetFirewallRule" not in allow_script(1, 2, PYTHON)
    with pytest.raises(RuntimeError):
        allow_script(1, 2, 'C:\\a"b\\python.exe')


@pytest.mark.skipif(shutil.which("powershell") is None, reason="needs Windows PowerShell")
def test_script_is_valid_powershell() -> None:
    # Only parsed, never run.
    check = (
        "$errors = $null; [void][System.Management.Automation.Language.Parser]::ParseInput("
        "[Console]::In.ReadToEnd(), [ref]$null, [ref]$errors); exit $errors.Count"
    )
    script = allow_script(27110, 27110, r"C:\O'Brien\python.exe", ["{A}", r"TCP Query User{B}C:\python.exe"])
    done = subprocess.run(["powershell", "-NoProfile", "-Command", check], input=script, text=True, timeout=60)
    assert done.returncode == 0


def test_allow_checks_the_result(monkeypatch) -> None:
    scripts = []
    rules = {}
    monkeypatch.setattr(firewall, "_run_as_admin", lambda script, window=0: scripts.append(script))
    monkeypatch.setattr(firewall, "read_rules", lambda: rules)
    monkeypatch.setattr(firewall, "current_program", lambda: PYTHON)
    with pytest.raises(RuntimeError):
        firewall.allow_multiplayer(27110, 27110)
    rules.update(_ours())
    assert firewall.allow_multiplayer(27110, 27110).rules == "ready"
    assert len(scripts) == 2


@pytest.mark.skipif(sys.platform != "win32", reason="Windows only")
def test_reads_this_computer() -> None:
    assert firewall.current_program().lower().endswith(".exe")
    assert isinstance(firewall.read_rules(), dict)
