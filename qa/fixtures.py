"""Fictitious, inert inputs for the offline package and release exercises."""

from hashlib import sha256
from io import BytesIO
import zipfile


def sample_files() -> dict[str, bytes]:
    return {
        "SampleQA/SampleQA.toc": (
            b"## Interface: 16001\n"
            b"## Title: SampleQA\n"
            b"## Author: Giribaldi_TTV\n"
            b"## Version: 0.1.0\n"
            b"Example.lua\n"
        ),
        "SampleQA/Example.lua": b"-- Fictitious offline fixture. No addon behavior.\n",
    }


def package(files: dict[str, bytes]) -> tuple[bytes, list[dict]]:
    """Produce reproducible test inputs. Never generate real approvals this way."""
    stream = BytesIO()
    inventory = []
    with zipfile.ZipFile(stream, "w") as archive:
        for path, content in sorted(files.items()):
            item = zipfile.ZipInfo(path, (2000, 1, 1, 0, 0, 0))
            item.create_system = 3
            item.external_attr = (0o40755 if path.endswith("/") else 0o100644) << 16
            archive.writestr(item, content)
            if not path.endswith("/"):
                inventory.append({
                    "path": path,
                    "sha256": sha256(content).hexdigest(),
                    "kind": "original",
                    "source": "invented fixture only",
                    "license": "fictional test label",
                    "reviewer": "imaginary reviewer",
                    "review": "approved",
                })
    return stream.getvalue(), inventory


def example() -> tuple[bytes, list[dict]]:
    return package(sample_files())
