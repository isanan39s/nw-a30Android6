import struct
import sys

path = sys.argv[1]
with open(path, "r+b") as f:
    data = bytearray(f.read())

e_phoff = struct.unpack_from("<I", data, 28)[0]
e_phentsize = struct.unpack_from("<H", data, 42)[0]
e_phnum = struct.unpack_from("<H", data, 44)[0]

loads = []
dyn_off = 0
dyn_sz = 0
for i in range(e_phnum):
    off = e_phoff + i * e_phentsize
    p_type, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz, p_flags, p_align = struct.unpack_from("<8I", data, off)
    if p_type == 1:  # PT_LOAD
        loads.append((p_vaddr, p_offset, p_filesz))
    elif p_type == 2:  # PT_DYNAMIC
        dyn_off, dyn_sz = p_offset, p_filesz

min_vaddr = min(v for v, _, _ in loads)
print(f"min_vaddr = 0x{min_vaddr:x}")
if min_vaddr == 0:
    print("Nothing to fix.")
    sys.exit(0)

def v2f(v):
    for pv, po, pf in loads:
        if pv <= v < pv + pf:
            return v - pv + po
    return None

rel_vaddr = rel_sz = 0
for off in range(dyn_off, dyn_off + dyn_sz, 8):
    tag, val = struct.unpack_from("<II", data, off)
    if tag == 0:
        break
    elif tag == 17:  # DT_REL
        rel_vaddr = val
    elif tag == 18:  # DT_RELSZ
        rel_sz = val

rel_off = v2f(rel_vaddr)
count = 0
for off in range(rel_off, rel_off + rel_sz, 8):
    r_offset, r_info = struct.unpack_from("<II", data, off)
    if (r_info & 0xff) == 23:  # R_ARM_RELATIVE
        foff = v2f(r_offset)
        if foff is not None:
            val = struct.unpack_from("<I", data, foff)[0]
            struct.pack_into("<I", data, foff, (val + min_vaddr) & 0xffffffff)
            count += 1

with open(path, "wb") as f:
    f.write(data)
print(f"Fixed {count} R_ARM_RELATIVE entries (+0x{min_vaddr:x}) in {path}")
