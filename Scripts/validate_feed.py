"""Check the Sparkle item against the actual packaged bundle and enclosure."""
import base64
import pathlib
import plistlib
import sys
import xml.etree.ElementTree as xml

feed, plist, expected = sys.argv[1:]
info = plistlib.loads(pathlib.Path(plist).read_bytes())
namespace = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
channel = xml.parse(feed).getroot().find("channel")
if channel is None or channel.findtext(namespace + "bundleIdentifier") != info["CFBundleIdentifier"]:
    sys.exit("Unexpected update target.")
items = channel.findall("item")
if len(items) != 1 or items[0].findtext(namespace + "version") != info["CFBundleVersion"]:
    sys.exit("Unexpected build number.")
if items[0].findtext(namespace + "shortVersionString") != info["CFBundleShortVersionString"]:
    sys.exit("Unexpected release version.")
archive = items[0].find("enclosure")
if archive is None or archive.get("url") != expected:
    sys.exit("Unexpected archive URL.")
if int(archive.get("length", 0)) != pathlib.Path(feed).with_name("SayGo.zip").stat().st_size:
    sys.exit("Archive size mismatch.")
signature = archive.get(namespace + "edSignature", "")
if len(base64.b64decode(signature, validate=True)) != 64:
    sys.exit("Missing signature.")
print(signature)
