"""Makes a small disc image in the format of the Xbox 360 from a folder with made-up files. usage: make_image.py <folder> <image>"""
import os, struct, sys

SECTOR = 2048


def make(folder, image):
    data, place = bytearray(), [33]  # the header is in sector 32

    def store(content):
        sector = place[0]
        place[0] += max(1, -(-len(content) // SECTOR))
        start = sector * SECTOR
        data.extend(b"\0" * (start + max(1, -(-len(content) // SECTOR)) * SECTOR - len(data)))
        data[start:start + len(content)] = content
        return sector, len(content)

    def listing(path):
        # A binary tree of names. A sorted chain to the right is one too.
        names = sorted(os.listdir(path), key=str.upper)
        parts, at = [], 0
        for i, name in enumerate(names):
            full = os.path.join(path, name)
            if os.path.isdir(full):
                sector, size, flags = *listing(full), 0x10
            else:
                with open(full, "rb") as f:
                    sector, size, flags = *store(f.read()), 0x80
            length = 14 + len(name)
            padded = (length + 3) // 4 * 4
            if at % SECTOR + padded > SECTOR:
                at = -(-at // SECTOR) * SECTOR
            parts.append((at, name, sector, size, flags, padded))
            at += padded
        out = bytearray(b"\xff" * max(at, 1))
        for i, (start, name, sector, size, flags, padded) in enumerate(parts):
            right = parts[i + 1][0] // 4 if i + 1 < len(parts) else 0
            out[start:start + 14 + len(name)] = struct.pack("<HHIIBB", 0, right, sector, size, flags, len(name)) + name.encode()
        out += b"\xff" * (-len(out) % SECTOR)
        return store(bytes(out))
    sector, size = listing(folder)
    head = b"MICROSOFT*XBOX*MEDIA" + struct.pack("<II", sector, size)
    data[32 * SECTOR:32 * SECTOR + len(head)] = head
    with open(image, "wb") as f:
        f.write(data)


if __name__ == "__main__":
    make(sys.argv[1], sys.argv[2])
