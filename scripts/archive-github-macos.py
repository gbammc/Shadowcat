#!/usr/bin/env python3
from argparse import ArgumentParser
import lzma
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory


parser = ArgumentParser(description="Compress the notarized Shadowcat app for GitHub Releases.")
parser.add_argument("app", type=Path)
parser.add_argument("output", type=Path)
args = parser.parse_args()

app = args.app.resolve()
output = args.output.absolute()
if app.name != "Shadowcat.app" or not (app / "Contents/Info.plist").is_file():
    parser.error("expected a Shadowcat.app bundle")
if not output.name.endswith(".tar.xz") or output.resolve().is_relative_to(app):
    parser.error("expected a .tar.xz output path outside the app bundle")

# The dictionary spans both executables so LZMA can reuse their shared Libbox bytes.
filters = [{
    "id": lzma.FILTER_LZMA2,
    "preset": 6,
    "dict_size": 256 * 1024 * 1024,
}]

output.parent.mkdir(parents=True, exist_ok=True)
with TemporaryDirectory(dir=output.parent) as directory:
    archive = Path(directory) / output.name
    command = ["/usr/bin/tar", "--no-xattrs", "-cf", "-", "-C", str(app.parent), app.name]
    with subprocess.Popen(command, stdout=subprocess.PIPE) as tar:
        with tar.stdout as contents, lzma.open(archive, "wb", filters=filters) as compressed:
            shutil.copyfileobj(contents, compressed)
        if tar.wait():
            raise subprocess.CalledProcessError(tar.returncode, command)
    archive.replace(output)
