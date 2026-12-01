#!/usr/bin/env python3
"""Walk an Apple flattened device tree the way GoyaDarwinBoot.efi does and print the nodes
and the /chosen/memory-map slots. Usage: check-devicetree.py DeviceTree.bin"""
import struct, sys

data = open(sys.argv[1], 'rb').read()

def node(off, depth, path):
    nprops, nkids = struct.unpack_from('<II', data, off)
    off += 8
    props = {}
    for _ in range(nprops):
        name = data[off:off + 32].split(b'\0')[0].decode()
        length = struct.unpack_from('<I', data, off + 32)[0] & 0x7FFFFFFF
        props[name] = data[off + 36:off + 36 + length]
        off += 36 + ((length + 3) & ~3)
    nm = props.get('name', b'?').split(b'\0')[0].decode()
    p = path + '/' + nm if depth else '/'
    print('  ' * depth + p, '(%d props)' % nprops)
    if p == '//chosen/memory-map' or p.endswith('/chosen/memory-map'):
        for k, v in props.items():
            if k != 'name':
                print('  ' * depth + '    %s len %d' % (k, len(v)))
    for _ in range(nkids):
        off = node(off, depth + 1, p if depth else '')
    return off

end = node(0, 0, '')
print('parsed %d of %d bytes' % (end, len(data)))
sys.exit(0 if end == len(data) else 1)
