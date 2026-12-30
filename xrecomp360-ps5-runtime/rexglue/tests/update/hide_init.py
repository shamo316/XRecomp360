# SPDX-License-Identifier: GPL-3.0-or-later
# The console's loader is not known to run a module's constructors, so ours must not rely on it. This hides them from the loader of Linux.
import struct,sys
d=bytearray(open(sys.argv[1],'rb').read()); off,=struct.unpack_from('<Q',d,32); n,=struct.unpack_from('<H',d,56); hidden=0
for i in range(n):
    t,f,o,v,p,fs=struct.unpack_from('<IIQQQQ',d,off+56*i)
    if t==2:
        for a in range(o,o+fs,16):
            tag,=struct.unpack_from('<q',d,a)
            if tag in (12,13,25,26,27,28): struct.pack_into('<q',d,a,0x6ffffe00+tag); hidden+=1
open(sys.argv[1],'wb').write(d); print(hidden,'entries hidden')
