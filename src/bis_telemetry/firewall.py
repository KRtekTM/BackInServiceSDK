"""Windows Firewall rules for the multiplayer ports chosen in the launcher.

The webserver has no rule: it listens on 127.0.0.1 only and Windows never
filters traffic inside one computer.
"""

from __future__ import annotations

import ctypes
import os
import subprocess
import sys
from collections.abc import Collection, Mapping
from dataclasses import dataclass

RELAY_RULE = "BackInServiceSDK-relay"
CLIENT_RULE = "BackInServiceSDK-client"
RULES_KEY = r"SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\FirewallRules"

_TCP = "6"
_ERROR_CANCELLED = 1223


@dataclass(frozen=True)
class FirewallState:
    """`rules` is "missing", "outdated" (another port or Python), or "ready"."""

    rules: str
    blocking: tuple[str, ...] = ()  # names of foreign rules that win over ours

    def summary(self) -> str:
        if self.rules == "ready" and self.blocking:
            return (
                "Pravidla firewallu jsou nastavená, jiné pravidlo Windows ale Python dál blokuje, "
                "takže se k tvojí relay nemusí jít připojit."
            )
        if self.rules == "ready":
            return "Firewall pouští multiplayer relay i klienta."
        return "Pravidla SDK ve firewallu nejsou."


def current_program() -> str:
    """The file of the running process, which is what the firewall compares.

    In a virtual environment sys.executable is only a starter of another one.
    """
    if sys.platform != "win32":
        return sys.executable
    buffer = ctypes.create_unicode_buffer(32768)
    if not ctypes.windll.kernel32.GetModuleFileNameW(None, buffer, len(buffer)):
        return sys.executable
    return buffer.value


def read_rules() -> dict[str, str]:
    """Local rules by name. Needs no administrator, unlike a change."""
    if sys.platform != "win32":
        return {}
    import winreg

    rules: dict[str, str] = {}
    try:
        with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, RULES_KEY) as key:
            for index in range(winreg.QueryInfoKey(key)[1]):
                name, value, _kind = winreg.EnumValue(key, index)
                if isinstance(value, str):
                    rules[name] = value
    except OSError:
        pass  # changed while being read, the next refresh sees it whole
    return rules


def _fields(rule: str) -> dict[str, list[str]]:
    fields: dict[str, list[str]] = {}
    for part in rule.split("|"):
        name, separator, value = part.partition("=")
        if separator:
            fields.setdefault(name, []).append(value)
    return fields


def _same_program(fields: Mapping[str, list[str]], program: str) -> bool:
    return any(
        os.path.normcase(os.path.expandvars(app)) == os.path.normcase(program) for app in fields.get("App", ())
    )


def inspect_firewall(
    relay_port: int,
    client_port: int,
    *,
    program: str | None = None,
    rules: Mapping[str, str] | None = None,
) -> FirewallState:
    program = current_program() if program is None else program
    rules = read_rules() if rules is None else rules

    def ready(name: str, direction: str, port_field: str, port: int) -> bool:
        fields = _fields(rules.get(name, ""))
        return (
            fields.get("Action") == ["Allow"]
            and fields.get("Active") == ["TRUE"]
            and fields.get("Dir") == [direction]
            and fields.get("Protocol") == [_TCP]
            and fields.get(port_field) == [str(port)]
            and _same_program(fields, program)
        )

    if ready(RELAY_RULE, "In", "LPort", relay_port) and ready(CLIENT_RULE, "Out", "RPort", client_port):
        state = "ready"
    elif RELAY_RULE in rules or CLIENT_RULE in rules:
        state = "outdated"
    else:
        state = "missing"

    blocking = []
    for name, rule in rules.items():
        if "Action=Block" not in rule or "Dir=In" not in rule:
            continue
        fields = _fields(rule)
        if (
            fields.get("Active") == ["TRUE"]
            and fields.get("Protocol", [_TCP]) == [_TCP]
            and str(relay_port) in fields.get("LPort", [str(relay_port)])
            and _same_program(fields, program)
        ):
            blocking.append(name)
    return FirewallState(state, tuple(blocking))


def _quote(text: str) -> str:
    # PowerShell takes the typographic quotes for an apostrophe as well.
    for quote in "'\u2018\u2019\u201a\u201b":
        text = text.replace(quote, quote * 2)
    if '"' in text:
        raise RuntimeError("Cesta k Pythonu obsahuje nepovolený znak.")
    return f"'{text}'"


def _remove_command() -> str:
    names = f"{_quote(RELAY_RULE)},{_quote(CLIENT_RULE)}"
    # Asking for the missing ones by name would be an error.
    return f"Get-NetFirewallRule | Where-Object {{ {names} -contains $_.Name }} | Remove-NetFirewallRule"


def allow_script(relay_port: int, client_port: int, program: str, unblock: Collection[str] = ()) -> str:
    """Replaces our two rules, so an old port does not stay open."""
    app = _quote(program)
    commands = [
        _remove_command(),
        f"New-NetFirewallRule -Name {_quote(RELAY_RULE)} -DisplayName 'Back in Service SDK: multiplayer relay' "
        f"-Direction Inbound -Action Allow -Profile Any -Protocol TCP -LocalPort {int(relay_port)} -Program {app}",
        f"New-NetFirewallRule -Name {_quote(CLIENT_RULE)} -DisplayName 'Back in Service SDK: multiplayer klient' "
        f"-Direction Outbound -Action Allow -Profile Any -Protocol TCP -RemotePort {int(client_port)} -Program {app}",
    ]
    if unblock:
        names = ",".join(_quote(name) for name in unblock)
        commands.append(
            f"Get-NetFirewallRule | Where-Object {{ {names} -contains $_.Name }} | Disable-NetFirewallRule"
        )
    return "; ".join(commands)


def _run_as_admin(script: str, window: int = 0) -> None:
    """Runs PowerShell after the Windows prompt and waits for its end."""
    if sys.platform != "win32":
        raise RuntimeError("Pravidla firewallu jde nastavit jen ve Windows.")
    from ctypes import wintypes

    class ShellExecuteInfo(ctypes.Structure):
        _fields_ = [
            ("cbSize", wintypes.DWORD),
            ("fMask", wintypes.ULONG),
            ("hwnd", wintypes.HWND),
            ("lpVerb", wintypes.LPCWSTR),
            ("lpFile", wintypes.LPCWSTR),
            ("lpParameters", wintypes.LPCWSTR),
            ("lpDirectory", wintypes.LPCWSTR),
            ("nShow", ctypes.c_int),
            ("hInstApp", wintypes.HINSTANCE),
            ("lpIDList", ctypes.c_void_p),
            ("lpClass", wintypes.LPCWSTR),
            ("hkeyClass", wintypes.HKEY),
            ("dwHotKey", wintypes.DWORD),
            ("hIcon", wintypes.HANDLE),
            ("hProcess", wintypes.HANDLE),
        ]

    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    shell32 = ctypes.WinDLL("shell32", use_last_error=True)
    kernel32.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
    kernel32.GetExitCodeProcess.argtypes = [wintypes.HANDLE, ctypes.POINTER(wintypes.DWORD)]
    kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
    shell32.ShellExecuteExW.argtypes = [ctypes.POINTER(ShellExecuteInfo)]

    # Not from PATH or a variable: this program gets the administrator rights.
    system = ctypes.create_unicode_buffer(260)
    kernel32.GetSystemDirectoryW(system, len(system))
    guarded = f"$ErrorActionPreference='Stop'; try {{ {script}; exit 0 }} catch {{ exit 1 }}"

    info = ShellExecuteInfo()
    info.cbSize = ctypes.sizeof(info)
    info.fMask = 0x40 | 0x100  # keep the process handle, finish before returning
    info.hwnd = window or None
    info.lpVerb = "runas"
    info.lpFile = system.value + r"\WindowsPowerShell\v1.0\powershell.exe"
    info.lpParameters = subprocess.list2cmdline(["-NoProfile", "-NonInteractive", "-Command", guarded])
    info.lpDirectory = system.value
    info.nShow = 0
    if not shell32.ShellExecuteExW(ctypes.byref(info)):
        error = ctypes.get_last_error()
        if error == _ERROR_CANCELLED:
            raise RuntimeError("Firewall se nezměnil, protože změna nedostala práva správce.")
        raise RuntimeError(f"Firewall se nepodařilo změnit: {ctypes.FormatError(error)}")
    try:
        if kernel32.WaitForSingleObject(info.hProcess, 60_000) != 0:
            raise RuntimeError("Windows na změnu firewallu dlouho neodpovídá. Za chvíli zkontroluj její stav.")
        code = wintypes.DWORD()
        kernel32.GetExitCodeProcess(info.hProcess, ctypes.byref(code))
    finally:
        kernel32.CloseHandle(info.hProcess)
    if code.value != 0:
        raise RuntimeError("Windows změnu firewallu odmítl. Firewall možná spravuje jiný program nebo správce sítě.")


def allow_multiplayer(
    relay_port: int, client_port: int, *, unblock: Collection[str] = (), window: int = 0
) -> FirewallState:
    program = current_program()
    _run_as_admin(allow_script(relay_port, client_port, program, unblock), window)
    state = inspect_firewall(relay_port, client_port, program=program)
    if state.rules != "ready":
        raise RuntimeError("Pravidla firewallu se po změně nenašla.")
    return state


def remove_multiplayer(*, window: int = 0) -> FirewallState:
    _run_as_admin(_remove_command(), window)
    return FirewallState("missing")
