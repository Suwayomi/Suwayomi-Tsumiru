#!/usr/bin/env bash
# Usage: tool/add_metainfo_release.sh [--check] [YYYY-MM-DD] [NOTES_FILE]
set -euo pipefail

render_description() {
  python3 - "$1" <<'PY'
import re
import sys

path = sys.argv[1]
try:
    with open(path, encoding="utf-8") as f:
        text = f.read()
except OSError as exc:
    print(f"could not read notes file {path}: {exc}", file=sys.stderr)
    sys.exit(1)

text = text.replace("\r\n", "\n").replace("\r", "\n")
text = re.sub(r"<!--.*?-->", "", text, flags=re.DOTALL)

handle = r"@[A-Za-z0-9_-]+(?:\[bot\])?"
handles = rf"{handle}(?:(?:,\s*(?:and\s+)?|\s+and\s+|\s*&\s*){handle})*"
credit_re = re.compile(
    rf"(?:\s*\((?:by\s+)?{handles}\)|(?:\s+by|\s*[,—–-])?\s+{handles})\.?\s*$"
)
bold_re = re.compile(r"\*\*(.+?)\*\*")
install_re = re.compile(r"^##\s+Install\b")

items = []
for raw_line in text.split("\n"):
    if install_re.match(raw_line):
        break
    if not raw_line.startswith("- "):
        continue
    line = raw_line[2:]
    line = credit_re.sub("", line)
    line = bold_re.sub(r"\1", line)
    line = line.replace("`", "")
    line = line.strip()
    if not line:
        continue
    line = line.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
    items.append(line)

if not items:
    print(f"no release-note bullets found in {path}", file=sys.stderr)
    sys.exit(1)

print("      <description>")
print("        <ul>")
for item in items:
    print(f"          <li>{item}</li>")
print("        </ul>")
print("      </description>")
PY
}

check_files() {
  local version="$1"
  shift
  python3 - "$version" "$@" <<'PY'
import sys
import xml.etree.ElementTree as ET

version = sys.argv[1]
files = sys.argv[2:]
failed = 0

for path in files:
    try:
        root = ET.parse(path).getroot()
    except ET.ParseError as exc:
        print(f"{path}: invalid XML: {exc}", file=sys.stderr)
        failed = 1
        continue
    release = root.find("./releases/release")
    newest = release.get("version") if release is not None else ""
    if newest != version:
        print(
            f"{path}: newest release is {newest}, pubspec is {version}. "
            f"Run tool/add_metainfo_release.sh <YYYY-MM-DD> <notes-file> and commit.",
            file=sys.stderr,
        )
        failed = 1
        continue
    desc = release.find("description")
    items = [li for li in desc.findall(".//li") if (li.text or "").strip()] if desc is not None else []
    if not items:
        print(
            f"{path}: release {version} has no <description> with <li> items. "
            f"Run tool/add_metainfo_release.sh <YYYY-MM-DD> <notes-file> and commit.",
            file=sys.stderr,
        )
        failed = 1

sys.exit(failed)
PY
}

update_file() {
  local path="$1"
  local version="$2"
  local date="$3"
  local desc="$4"
  python3 - "$path" "$version" "$date" "$desc" <<'PY'
import re
import sys

path, version, date, desc = sys.argv[1:5]
with open(path, encoding="utf-8") as f:
    content = f.read()

first_release_re = re.compile(
    r"(<releases>\s*\n)(    <release\b([^>]*)>(.*?)</release>)",
    re.DOTALL,
)
match = first_release_re.search(content)

newest = ""
if match:
    ver_match = re.search(r'\bversion="([^"]*)"', match.group(3))
    if ver_match:
        newest = ver_match.group(1)

if newest == version:
    if not desc:
        sys.exit(0)
    block = match.group(2)
    if "<description" in block:
        sys.exit(0)
    if "      <url " in block:
        updated_block = block.replace("      <url ", f"{desc}\n      <url ", 1)
    else:
        updated_block = block.replace("    </release>", f"{desc}\n    </release>", 1)
    updated = content[: match.start(2)] + updated_block + content[match.end(2) :]
else:
    url_line = f'      <url type="details">https://github.com/Suwayomi/Suwayomi-Tsumiru/releases/tag/v{version}</url>'
    if desc:
        entry = (
            f'    <release version="{version}" date="{date}">\n'
            f"{desc}\n"
            f"{url_line}\n"
            f"    </release>"
        )
    else:
        entry = (
            f'    <release version="{version}" date="{date}">\n'
            f"{url_line}\n"
            f"    </release>"
        )
    if "<releases>" not in content:
        print(f"{path}: could not find <releases> element", file=sys.stderr)
        sys.exit(1)
    updated = content.replace("<releases>", f"<releases>\n{entry}", 1)

with open(path, "w", encoding="utf-8") as f:
    f.write(updated)
PY
}

main() {
  local root version date notes_file desc
  root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  version="$(sed -n 's/^version: \([0-9][0-9.]*\)+.*/\1/p' "$root/pubspec.yaml")"
  local files=(
    "$root/flatpak/app.tsumiru.Tsumiru.metainfo.xml"
    "$root/flatpak/io.github.aaronbamblett.tsumiru.metainfo.xml"
  )

  if [[ -z "$version" ]]; then
    echo "could not read version from $root/pubspec.yaml" >&2
    exit 1
  fi

  if [[ "${1:-}" == "--check" ]]; then
    check_files "$version" "${files[@]}"
    exit $?
  fi

  date="${1:-$(date -u +%F)}"
  notes_file="${2:-}"
  desc=""

  if [[ -n "$notes_file" ]]; then
    desc="$(render_description "$notes_file")"
  fi

  local f
  for f in "${files[@]}"; do
    update_file "$f" "$version" "$date" "$desc"
  done
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
