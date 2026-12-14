"""Check the staged Git snapshot without printing any matched values."""

from pathlib import Path, PurePosixPath
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
EXCLUDED = {
    ".p8", ".pem", ".cer", ".crt", ".pfx", ".p12", ".key", ".mobileprovision",
    ".provisionprofile", ".ipa", ".xcconfig", ".xcuserstate", ".sqlite",
    ".sqlite3", ".db", ".csv", ".log", ".ips", ".har", ".zip", ".ndjson",
    ".m3u", ".m3u8", ".storekit", ".dmp", ".keystore", ".jks",
}
CHECKS = {
    "private-key block": rb"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----",
    "Git credential": rb"\b(?:gh[pousr]_[a-zA-Z0-9]{30,}|github_pat_[a-zA-Z0-9_]{35,})",
    "cloud credential": rb"\b(?:AKIA[A-Z0-9]{16}|AIza[a-zA-Z0-9_-]{34,}|sb_(?:secret|publishable)_[a-zA-Z0-9_-]{20,})",
    "JWT": rb"eyJ[a-zA-Z0-9_-]{12,}\.eyJ[a-zA-Z0-9_-]{12,}\.[a-zA-Z0-9_-]{12,}",
    "local user path": rb"(?i)(?:[a-z]:[/\\]+users[/\\]+|/(?:home|Users)/)[^/\\\s]+[/\\]",
    "literal build team": rb'(?im)^\s*DEVELOPMENT_TEAM\s*[:=]\s*["\x27]?[A-Z0-9]{10}\b',
    "hardcoded API credential": rb"""(?i)(?:api[_-]?key|auth[_-]?token|client[_-]?secret)\s*[:=]\s*['"][a-zA-Z0-9_-]{24,}""",
}
MEDIA = {
    "Resources/audio-test-tone.m4a", "Resources/silent-h264.mp4",
    "Resources/playback-demo.mp4",
    "Resources/Assets.xcassets/AppIcon.appiconset/CarPlayVideoIcon.png",
    "Resources/Assets.xcassets/CarPlayVideoMark.imageset/CarPlayVideoMark.png",
}


def git(*args, data=None):
    return subprocess.run(["git", *args], cwd=ROOT, input=data,
                          stdout=subprocess.PIPE, check=True).stdout


def staged_files():
    entries = []
    for record in git("ls-files", "--stage", "-z").split(b"\0"):
        if not record:
            continue
        meta, name = record.split(b"\t", 1)
        mode, oid, stage = meta.split()
        if stage != b"0" or mode not in (b"100644", b"100755"):
            raise ValueError("Resolve conflicts and review symlinks or submodules before exporting")
        entries.append((oid, name.decode("utf-8")))
    if not entries:
        raise ValueError("No files in the index")
    stream = git("cat-file", "--batch", data=b"".join(oid + b"\n" for oid, _ in entries))
    pos = 0
    for oid, name in entries:
        end = stream.index(b"\n", pos)
        actual, kind, size = stream[pos:end].split()
        if actual != oid or kind != b"blob":
            raise ValueError("Unrecognized Git object")
        pos = end + 1
        yield name, stream[pos:pos + int(size)]
        pos += int(size) + 1


def issues(name, data):
    path = PurePosixPath(name)
    if path.suffix.lower() in EXCLUDED or path.name.startswith(".env") or path.name in {
        ".netrc", ".npmrc", ".DS_Store", "credentials.json", "secrets.json"
    } or any(part.endswith((".xcresult", ".xcodeproj", ".xcarchive")) for part in path.parts):
        yield "local file or build output"
    if b"\0" in data:
        if name not in MEDIA:
            yield "unreviewed binary"
        return
    for label, pattern in CHECKS.items():
        if re.search(pattern, data):
            yield label


def main():
    count = 0
    failed = False
    for name, data in staged_files():
        count += 1
        for label in issues(name, data):
            print(f"{name} [{label}]", file=sys.stderr)
            failed = True
    print(f"Checked {count} staged files. Manually review new integrations and media.")
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
