"""Package the first IP-mode release for upload from the Flutter app."""

import argparse
import io
from pathlib import Path
import tarfile


def main():
    deploy = Path(__file__).resolve().parent
    workspace = deploy.parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=workspace / "blog")
    parser.add_argument(
        "--output", type=Path,
        default=workspace / "mobile/assets/deploy/blog-ip.tar.gz",
    )
    args = parser.parse_args()
    files = ("app.py", "requirements.txt", "templates", "static")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    temporary = args.output.with_suffix(".tmp")
    with tarfile.open(temporary, "w:gz") as archive:
        for name in files:
            archive.add(args.source / name, arcname=name)
        for name in ("deploy-ip.sh", "launch-blog.sh", "server-console-blog.service"):
            contents = (deploy / name).read_text(encoding="utf-8").encode("utf-8")
            entry = tarfile.TarInfo(name)
            entry.size = len(contents)
            entry.mode = 0o644
            archive.addfile(entry, io.BytesIO(contents))
    temporary.replace(args.output)
    setup = (deploy / "setup-ubuntu.sh").read_text(encoding="utf-8")
    (args.output.parent / "setup-ubuntu.sh").write_bytes(setup.encode("utf-8"))
    print(args.output)


if __name__ == "__main__":
    main()
