# 1 while a program of Wispr Flow has a microphone open (CoreAudio's process list, as the app measures it), else 0
import ctypes, struct
ca = ctypes.CDLL('/System/Library/Frameworks/CoreAudio.framework/CoreAudio'); pc = ctypes.CDLL('/usr/lib/libproc.dylib')
def get(o, sel, n):
    a = (ctypes.c_uint32 * 3)(int.from_bytes(sel, 'big'), int.from_bytes(b'glob', 'big'), 0)
    b = (ctypes.c_uint32 * n)(); s = ctypes.c_uint32(4 * n)
    return list(b)[:s.value // 4] if ca.AudioObjectGetPropertyData(o, a, 0, None, ctypes.byref(s), b) == 0 else []
def path(pid):
    b = ctypes.create_string_buffer(4096); pc.proc_pidpath(pid, b, 4096); return b.value.decode()
print(int(any(get(p, b'piri', 1) == [1] and path(get(p, b'ppid', 1)[0]).startswith('/Applications/Wispr Flow.app/') for p in get(1, b'prs#', 1024))))
