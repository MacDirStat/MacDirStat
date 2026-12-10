"""Write release notes and the Sparkle appcast for the exact release archive."""

import argparse
import base64
import plistlib
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
RELEASES = "https://github.com/MacDirStat/MacDirStat/releases"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sparkle-bin", type=Path, required=True)
    parser.add_argument("--private-key-file", type=Path, required=True)
    args = parser.parse_args()

    with Path("Resources/Info.plist").open("rb") as file:
        info = plistlib.load(file)
    version = info["CFBundleShortVersionString"]
    build = info["CFBundleVersion"]
    minimum_os = info["LSMinimumSystemVersion"]
    feed_url = f"{RELEASES}/latest/download/appcast.xml"
    if info.get("SUFeedURL") != feed_url or not info.get(
        "SUVerifyUpdateBeforeExtraction"
    ):
        raise SystemExit("Configure the production Sparkle feed and archive verification first.")

    try:
        private_seed = base64.b64decode(args.private_key_file.read_text().strip(), validate=True)
        public_key = base64.b64decode(info["SUPublicEDKey"], validate=True)
    except (OSError, KeyError, ValueError):
        raise SystemExit("The Sparkle signing key or app public key is malformed.") from None
    if len(private_seed) != 32 or len(public_key) != 32:
        raise SystemExit("Sparkle EdDSA keys must contain 32 bytes.")
    # Derive the Ed25519 public key without importing the private key into a
    # login Keychain, which is unavailable on headless release runners.
    private_der = bytes.fromhex("302e020100300506032b657004220420") + private_seed
    with tempfile.NamedTemporaryFile() as private_der_file:
        private_der_file.write(private_der)
        private_der_file.flush()
        public_der = subprocess.check_output(
            ["openssl", "pkey", "-inform", "DER", "-in", private_der_file.name,
             "-pubout", "-outform", "DER"],
            stderr=subprocess.DEVNULL,
        )
    if public_der[-32:] != public_key:
        raise SystemExit("The Sparkle signing key does not match the app's public key.")

    changelog = Path("CHANGELOG.md").read_text()
    match = re.search(
        rf"^## {re.escape(version)}(?: [^\n]*)?\n(.*?)(?=^## |\Z)", changelog, re.M | re.S
    )
    if not match or not match[1].strip():
        raise SystemExit(f"Missing release notes for {version}.")
    notes = match[1].strip() + "\n\n"
    notes += "The download is not notarized. See the installation help if macOS shows a first-launch warning.\n"

    out = Path("releases") / version
    archive = out / f"MacDirStat-{version}-universal.zip"
    signature = subprocess.check_output(
        [args.sparkle_bin / "sign_update", "--ed-key-file", args.private_key_file, "-p", archive],
        text=True,
    ).strip()
    if len(base64.b64decode(signature, validate=True)) != 64:
        raise SystemExit("Sparkle did not return a valid archive signature.")

    ET.register_namespace("sparkle", SPARKLE)
    rss = ET.Element("rss", version="2.0")
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "MacDirStat Updates"
    ET.SubElement(channel, "link").text = feed_url
    ET.SubElement(channel, "description").text = "Stable MacDirStat releases"
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = f"MacDirStat {version}"
    ET.SubElement(item, f"{{{SPARKLE}}}version").text = build
    ET.SubElement(item, f"{{{SPARKLE}}}shortVersionString").text = version
    ET.SubElement(item, f"{{{SPARKLE}}}minimumSystemVersion").text = minimum_os
    ET.SubElement(item, "description", {f"{{{SPARKLE}}}format": "markdown"}).text = notes
    ET.SubElement(item, "enclosure", {
        "url": f"{RELEASES}/download/v{version}/{archive.name}",
        "length": str(archive.stat().st_size),
        "type": "application/octet-stream",
        f"{{{SPARKLE}}}edSignature": signature,
    })
    ET.indent(rss)
    ET.ElementTree(rss).write(out / "appcast.xml", encoding="utf-8", xml_declaration=True)
    (out / "release-notes.md").write_text(notes)


if __name__ == "__main__":
    main()
