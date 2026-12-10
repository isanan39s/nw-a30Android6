import subprocess
import sys

path = "/home/sou/git/nw-a30Android4.4/android60/work/mali_padded/libGLES_mali.so"
off = int(sys.argv[1], 16) if len(sys.argv) > 1 else 0x65d14
size = int(sys.argv[2], 0) if len(sys.argv) > 2 else 128

with open(path, "rb") as f:
    f.seek(off)
    data = f.read(size)

hex_str = " ".join(f"0x{b:02x}" for b in data)
p = subprocess.run(
    ["llvm-mc", "--disassemble", "--triple=armv7a-linux-androideabi"],
    input=hex_str,
    text=True,
    capture_output=True,
)
lines = [l for l in p.stdout.splitlines() if l.strip() and not l.strip().startswith(".")]
for i, l in enumerate(lines):
    print(f"0x{off + i*4:06x}: {l.strip()}")
if p.stderr:
    print("STDERR:", p.stderr, file=sys.stderr)
