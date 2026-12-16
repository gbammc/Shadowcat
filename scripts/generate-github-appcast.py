#!/usr/bin/env python3
from argparse import ArgumentParser
from datetime import datetime, timezone
from email.utils import format_datetime
from pathlib import Path
import plistlib
import shutil
import subprocess
import tarfile
from tempfile import NamedTemporaryFile
from xml.etree import ElementTree as XML
from urllib.parse import quote
from zipfile import ZipFile


def inspect_app(open_member):
    contents_path = "Shadowcat.app/Contents"
    with open_member(f"{contents_path}/Info.plist") as properties:
        app = plistlib.load(properties)

    executable_path = f"{contents_path}/MacOS/{app['CFBundleExecutable']}"
    with open_member(executable_path) as binary, NamedTemporaryFile() as executable:
        shutil.copyfileobj(binary, executable)
        executable.flush()
        architectures = subprocess.check_output(
            ["/usr/bin/lipo", "-archs", executable.name], text=True,
        ).split()
    return app, architectures


parser = ArgumentParser()
parser.add_argument("archive", type=Path)
parser.add_argument("sign_update", type=Path)
parser.add_argument("output", type=Path)
parser.add_argument("--notes", type=Path, required=True)
args = parser.parse_args()

if args.archive.name.endswith(".tar.xz"):
    content_type = "application/x-xz"
    with tarfile.open(args.archive, "r:xz") as archive:
        app, architectures = inspect_app(archive.extractfile)
elif args.archive.suffix == ".zip":
    content_type = "application/zip"
    with ZipFile(args.archive) as archive:
        app, architectures = inspect_app(archive.open)
else:
    parser.error("expected a .tar.xz or .zip update archive")

bundle_id = app["CFBundleIdentifier"]
version = app["CFBundleShortVersionString"]
build = app["CFBundleVersion"]
signature = subprocess.check_output(
    [str(args.sign_update.resolve()), "--account", bundle_id, "-p", str(args.archive)],
    text=True,
).strip()

namespace = "http://www.andymatuschak.org/xml-namespaces/sparkle"
XML.register_namespace("sparkle", namespace)

rss = XML.Element("rss", version="2.0")
channel = XML.SubElement(rss, "channel")
XML.SubElement(channel, "title").text = "Shadowcat for macOS"
XML.SubElement(channel, "link").text = app["SUFeedURL"]
XML.SubElement(channel, "description").text = "Shadowcat macOS updates"
XML.SubElement(channel, f"{{{namespace}}}bundleIdentifier").text = bundle_id
item = XML.SubElement(channel, "item")
XML.SubElement(item, "title").text = f"Shadowcat {version}"
XML.SubElement(item, "description", {f"{{{namespace}}}format": "markdown"}).text = args.notes.read_text(encoding="utf-8")
XML.SubElement(item, "pubDate").text = format_datetime(datetime.now(timezone.utc), usegmt=True)
XML.SubElement(item, f"{{{namespace}}}version").text = build
XML.SubElement(item, f"{{{namespace}}}shortVersionString").text = version
XML.SubElement(item, f"{{{namespace}}}minimumSystemVersion").text = app["LSMinimumSystemVersion"]
if architectures == ["arm64"]:
    XML.SubElement(item, f"{{{namespace}}}hardwareRequirements").text = "arm64"
XML.SubElement(item, "enclosure", {
    "url": f"https://github.com/gbammc/Shadowcat/releases/download/v{quote(version, safe='')}/{quote(args.archive.name)}",
    "length": str(args.archive.stat().st_size),
    "type": content_type,
    f"{{{namespace}}}edSignature": signature,
})

XML.indent(rss)
args.output.parent.mkdir(parents=True, exist_ok=True)
XML.ElementTree(rss).write(args.output, encoding="utf-8", xml_declaration=True)
subprocess.run(
    [str(args.sign_update.resolve()), "--account", bundle_id, str(args.output)],
    check=True,
)
