"""Drives a program inside a hidden Windows pseudo console (ConPTY).

Test-only code, standard library only. Keys are written to the pseudo console, so
nothing is ever typed into a window on the desktop.
"""
import ctypes
import re
import threading
import time
from ctypes import wintypes

from screen import Screen

k32 = ctypes.WinDLL("kernel32", use_last_error=True)

ANSI = re.compile(r"\x1b\[[0-9;?<>=]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(\x07|\x1b\\)|\x1b[()][0-9A-B]|\x1b[=>78MDEHc]")

EXTENDED_STARTUPINFO_PRESENT = 0x00080000
CREATE_UNICODE_ENVIRONMENT = 0x00000400
PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE = 0x00020016
STARTF_USESTDHANDLES = 0x00000100


class COORD(ctypes.Structure):
    _fields_ = [("X", ctypes.c_short), ("Y", ctypes.c_short)]


class STARTUPINFOW(ctypes.Structure):
    _fields_ = [
        ("cb", wintypes.DWORD), ("lpReserved", wintypes.LPWSTR), ("lpDesktop", wintypes.LPWSTR),
        ("lpTitle", wintypes.LPWSTR), ("dwX", wintypes.DWORD), ("dwY", wintypes.DWORD),
        ("dwXSize", wintypes.DWORD), ("dwYSize", wintypes.DWORD), ("dwXCountChars", wintypes.DWORD),
        ("dwYCountChars", wintypes.DWORD), ("dwFillAttribute", wintypes.DWORD), ("dwFlags", wintypes.DWORD),
        ("wShowWindow", wintypes.WORD), ("cbReserved2", wintypes.WORD), ("lpReserved2", ctypes.c_void_p),
        ("hStdInput", wintypes.HANDLE), ("hStdOutput", wintypes.HANDLE), ("hStdError", wintypes.HANDLE),
    ]


class STARTUPINFOEXW(ctypes.Structure):
    _fields_ = [("StartupInfo", STARTUPINFOW), ("lpAttributeList", ctypes.c_void_p)]


class PROCESS_INFORMATION(ctypes.Structure):
    _fields_ = [("hProcess", wintypes.HANDLE), ("hThread", wintypes.HANDLE),
                ("dwProcessId", wintypes.DWORD), ("dwThreadId", wintypes.DWORD)]


PHANDLE = ctypes.POINTER(wintypes.HANDLE)
k32.CreatePseudoConsole.argtypes = [COORD, wintypes.HANDLE, wintypes.HANDLE, wintypes.DWORD, PHANDLE]
k32.CreatePseudoConsole.restype = ctypes.c_long
k32.ClosePseudoConsole.argtypes = [wintypes.HANDLE]
k32.CreatePipe.argtypes = [PHANDLE, PHANDLE, ctypes.c_void_p, wintypes.DWORD]
k32.InitializeProcThreadAttributeList.argtypes = [ctypes.c_void_p, wintypes.DWORD, wintypes.DWORD,
                                                  ctypes.POINTER(ctypes.c_size_t)]
k32.UpdateProcThreadAttribute.argtypes = [ctypes.c_void_p, wintypes.DWORD, ctypes.c_size_t, ctypes.c_void_p,
                                          ctypes.c_size_t, ctypes.c_void_p, ctypes.c_void_p]
k32.CreateProcessW.argtypes = [wintypes.LPCWSTR, wintypes.LPWSTR, ctypes.c_void_p, ctypes.c_void_p, wintypes.BOOL,
                               wintypes.DWORD, ctypes.c_void_p, wintypes.LPCWSTR, ctypes.c_void_p,
                               ctypes.POINTER(PROCESS_INFORMATION)]
k32.ReadFile.argtypes = [wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(wintypes.DWORD),
                         ctypes.c_void_p]
k32.WriteFile.argtypes = k32.ReadFile.argtypes
k32.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
k32.GetExitCodeProcess.argtypes = [wintypes.HANDLE, ctypes.POINTER(wintypes.DWORD)]
k32.CloseHandle.argtypes = [wintypes.HANDLE]
k32.SetConsoleCtrlHandler.argtypes = [ctypes.c_void_p, wintypes.BOOL]


def _check(result, operation):
    if not result:
        raise OSError(f"{operation} failed with error {ctypes.get_last_error()}")


class ConsoleSession:
    def __init__(self, command_line, cwd, environment, columns=120, rows=40):
        # Some CI agents and IDE terminals start processes with Ctrl+C ignored, and
        # children inherit that. Restore the default so the tests see real behaviour.
        k32.SetConsoleCtrlHandler(None, False)
        self.columns, self.rows = columns, rows
        self._chunks = []
        self._mark = 0
        in_read, in_write, out_read, out_write = (wintypes.HANDLE() for _ in range(4))
        _check(k32.CreatePipe(ctypes.byref(in_read), ctypes.byref(in_write), None, 0), "CreatePipe")
        _check(k32.CreatePipe(ctypes.byref(out_read), ctypes.byref(out_write), None, 0), "CreatePipe")
        self._input, self._output = in_write, out_read
        self._console = wintypes.HANDLE()
        result = k32.CreatePseudoConsole(COORD(columns, rows), in_read, out_write, 0, ctypes.byref(self._console))
        if result != 0:
            raise OSError(f"CreatePseudoConsole failed: {result:#x}")

        size = ctypes.c_size_t(0)
        k32.InitializeProcThreadAttributeList(None, 1, 0, ctypes.byref(size))
        self._attributes = ctypes.create_string_buffer(size.value)
        _check(k32.InitializeProcThreadAttributeList(self._attributes, 1, 0, ctypes.byref(size)), "attribute list")
        _check(k32.UpdateProcThreadAttribute(self._attributes, 0, PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE, self._console,
                                             ctypes.sizeof(wintypes.HANDLE), None, None), "attribute")
        startup = STARTUPINFOEXW()
        startup.StartupInfo.cb = ctypes.sizeof(STARTUPINFOEXW)
        startup.lpAttributeList = ctypes.cast(self._attributes, ctypes.c_void_p)
        # Null std handles stop the child from inheriting this process's pipes.
        startup.StartupInfo.dwFlags = STARTF_USESTDHANDLES
        self._process = PROCESS_INFORMATION()
        block = "".join(f"{k}={v}\0" for k, v in sorted(environment.items(), key=lambda kv: kv[0].upper())) + "\0"
        _check(k32.CreateProcessW(None, ctypes.create_unicode_buffer(command_line), None, None, False,
                                  EXTENDED_STARTUPINFO_PRESENT | CREATE_UNICODE_ENVIRONMENT,
                                  ctypes.create_unicode_buffer(block), cwd, ctypes.byref(startup),
                                  ctypes.byref(self._process)), "CreateProcess")
        k32.CloseHandle(in_read)
        k32.CloseHandle(out_write)
        self._reader = threading.Thread(target=self._read, daemon=True)
        self._reader.start()

    def _read(self):
        buffer = ctypes.create_string_buffer(65536)
        count = wintypes.DWORD()
        while k32.ReadFile(self._output, buffer, 65536, ctypes.byref(count), None) and count.value:
            self._chunks.append(buffer.raw[: count.value])

    def raw(self):
        return b"".join(self._chunks).decode("utf-8", errors="replace")

    def text(self):
        """Everything printed so far, without escape sequences."""
        return ANSI.sub("", self.raw())

    def screen(self, history=0):
        """What the window would show right now, plus lines scrolled off the top."""
        screen = Screen(self.columns, self.rows)
        screen.feed(self.raw())
        return screen.snapshot(history)

    def is_running(self):
        return k32.WaitForSingleObject(self._process.hProcess, 0) != 0

    def send(self, keys, settle=0.4):
        time.sleep(settle)
        self._mark = len(self.text())
        data = keys.encode("utf-8")
        count = wintypes.DWORD()
        k32.WriteFile(self._input, data, len(data), ctypes.byref(count), None)

    def expect(self, needle, timeout=45):
        """Waits for text printed after the last send."""
        deadline = time.time() + timeout
        while time.time() < deadline:
            if needle in self.text()[self._mark:]:
                return
            if not self.is_running():
                time.sleep(0.5)
                if needle in self.text()[self._mark:]:
                    return
                break
            time.sleep(0.1)
        state = "running" if self.is_running() else "exited"
        raise AssertionError(f"did not see {needle!r} (process {state}). Screen:\n{self.screen()}")

    def wait_exit(self, timeout=30):
        if k32.WaitForSingleObject(self._process.hProcess, int(timeout * 1000)) != 0:
            raise AssertionError(f"process did not exit. Screen:\n{self.screen()}")
        code = wintypes.DWORD()
        k32.GetExitCodeProcess(self._process.hProcess, ctypes.byref(code))
        return code.value

    def close(self):
        """Same effect as closing the window: ends whatever is still attached."""
        if self._console:
            k32.ClosePseudoConsole(self._console)
            self._console = None
            self._reader.join(timeout=3)
            for handle in (self._input, self._output, self._process.hThread, self._process.hProcess):
                k32.CloseHandle(handle)
