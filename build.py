"""Собирает LivingDnD.pak (LSPK v18, без сжатия файлов) и архив для раздачи. Нужен пакет lz4."""
import hashlib
import struct
import sys
import zipfile
from pathlib import Path

import lz4.block

ROOT = Path(__file__).resolve().parent


def build_pak(src, dst):
    files = sorted(p for p in src.rglob("*") if p.is_file())
    data, entries, md5 = bytearray(b"\0" * 40), b"", hashlib.md5()
    for p in files:
        raw, name = p.read_bytes(), p.relative_to(src).as_posix().encode()
        assert len(name) < 256
        entries += struct.pack("<256sIHBBII", name, len(data), 0, 0, 0, len(raw), 0)
        data += raw
        md5.update(raw)
    packed = lz4.block.compress(entries, store_size=False)
    offset = len(data)
    data += struct.pack("<II", len(files), len(packed)) + packed
    data[:40] = b"LSPK" + struct.pack("<IQIBB16sH", 18, offset, len(data) - offset, 0, 0, md5.digest(), 1)
    dst.parent.mkdir(exist_ok=True)
    dst.write_bytes(data)


if __name__ == "__main__":
    dist = ROOT / "dist"
    build_pak(ROOT / "mod", dist / "LivingDnD.pak")
    with zipfile.ZipFile(dist / "LivingDnD.zip", "w", zipfile.ZIP_DEFLATED) as z:
        z.write(dist / "LivingDnD.pak", "LivingDnD/LivingDnD.pak")
        for f in ["install.bat", "start.bat", "start-text.bat", "check.bat", "README.md", "GUIDE.html"]:
            text = (ROOT / f).read_text(encoding="utf-8")
            z.writestr(f"LivingDnD/{f}", text.replace("\n", "\r\n"))
        for f in sorted((ROOT / "companion").glob("*.py")) + [ROOT / "companion" / n for n in ("requirements.txt", "lore.json")]:
            z.write(f, f"LivingDnD/companion/{f.name}")
    print("Готово:", dist, file=sys.stderr)
