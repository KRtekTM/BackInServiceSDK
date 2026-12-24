import ctypes
import ctypes.wintypes as w
import struct

k32 = ctypes.WinDLL("kernel32", use_last_error=True)
psapi = ctypes.WinDLL("psapi", use_last_error=True)

TH32CS_SNAPPROCESS = 0x2
TH32CS_SNAPMODULE = 0x8 | 0x10


class PROCESSENTRY32W(ctypes.Structure):
    _fields_ = [
        ("dwSize", w.DWORD),
        ("cntUsage", w.DWORD),
        ("th32ProcessID", w.DWORD),
        ("th32DefaultHeapID", ctypes.c_size_t),
        ("th32ModuleID", w.DWORD),
        ("cntThreads", w.DWORD),
        ("th32ParentProcessID", w.DWORD),
        ("pcPriClassBase", ctypes.c_long),
        ("dwFlags", w.DWORD),
        ("szExeFile", w.WCHAR * 260),
    ]


class MODULEENTRY32W(ctypes.Structure):
    _fields_ = [
        ("dwSize", w.DWORD),
        ("th32ModuleID", w.DWORD),
        ("th32ProcessID", w.DWORD),
        ("GlblcntUsage", w.DWORD),
        ("ProccntUsage", w.DWORD),
        ("modBaseAddr", ctypes.c_void_p),
        ("modBaseSize", w.DWORD),
        ("hModule", w.HMODULE),
        ("szModule", w.WCHAR * 256),
        ("szExePath", w.WCHAR * 260),
    ]


k32.CreateToolhelp32Snapshot.restype = w.HANDLE
pid = None
snap = k32.CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0)
entry = PROCESSENTRY32W()
entry.dwSize = ctypes.sizeof(PROCESSENTRY32W)
ok = k32.Process32FirstW(snap, ctypes.byref(entry))
while ok:
    if entry.szExeFile.lower() == "backinservice-win64-shipping.exe":
        pid = entry.th32ProcessID
        print("pid", pid)
        break
    ok = k32.Process32NextW(snap, ctypes.byref(entry))
k32.CloseHandle(snap)

snap = k32.CreateToolhelp32Snapshot(TH32CS_SNAPMODULE, pid)
mod = MODULEENTRY32W()
mod.dwSize = ctypes.sizeof(MODULEENTRY32W)
ok = k32.Module32FirstW(snap, ctypes.byref(mod))
base = None
size = None
while ok:
    if mod.szModule.lower() == "backinservice-win64-shipping.exe":
        base = mod.modBaseAddr
        size = mod.modBaseSize
        print("base", hex(base), "size", hex(size), mod.szExePath)
        break
    ok = k32.Module32NextW(snap, ctypes.byref(mod))
k32.CloseHandle(snap)

h = k32.OpenProcess(0x0410, False, pid)


def read(addr, n):
    buf = (ctypes.c_char * n)()
    got = ctypes.c_size_t(0)
    ok = k32.ReadProcessMemory(h, addr, buf, n, ctypes.byref(got))
    return bytes(buf[: got.value]) if ok else b""


rva = 0x8856948
meta_addr = base + rva
print("meta", hex(meta_addr), read(meta_addr, 16).hex())
current_block, cursor = struct.unpack("<II", read(meta_addr, 8))
print("CurrentBlock", current_block, "Cursor", cursor)
blocks_addr = meta_addr + 8
raw = read(blocks_addr, 8)
block0 = struct.unpack("<Q", raw)[0]
print("block0", hex(block0), read(block0, 16).hex())
# None entry
header = struct.unpack_from("<H", read(block0, 2))[0]
length = header >> 6
name = read(block0 + 2, length)
print("first name", name)
k32.CloseHandle(h)
