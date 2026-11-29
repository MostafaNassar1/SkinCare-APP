"""models.json and the ONNX files: read once, refused when a file is not the recorded one."""

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path

import onnxruntime

MANIFEST = "models.json"
NAMES = ("face", "pimples", "types", "wrinkles")


class ModelsUnavailable(Exception):
    """The model files are missing or not the recorded ones: scans cannot run."""


@dataclass(frozen=True)
class ModelFiles:
    version: str  # saved with every scan
    settings: dict[str, dict]  # name -> its frozen settings
    paths: dict[str, Path]


def load_manifest(folder: str | Path) -> ModelFiles:
    """Read models.json and check every file's SHA-256."""
    if not folder:
        raise ModelsUnavailable("SCAN_MODELS_DIR is not set")
    folder = Path(folder)
    try:
        manifest = json.loads((folder / MANIFEST).read_text(encoding="utf-8"))
        version, models = manifest["version"], manifest["models"]
        settings = {name: models[name] for name in NAMES}
        paths = {name: folder / settings[name]["file"] for name in NAMES}
        hashes = {name: settings[name]["sha256"] for name in NAMES}
    except (OSError, ValueError, KeyError) as exc:
        raise ModelsUnavailable(f"{folder / MANIFEST}: {exc!r}") from exc
    for name, path in paths.items():
        try:
            with path.open("rb") as file:  # in pieces: the largest model is 93 MB
                found = hashlib.file_digest(file, "sha256").hexdigest()
        except OSError as exc:
            raise ModelsUnavailable(f"{path}: {exc!r}") from exc
        if found != hashes[name]:
            raise ModelsUnavailable(f"{path} is not the recorded model (SHA-256 differs)")
    return ModelFiles(version=version, settings=settings, paths=paths)


def open_session(path: Path, threads: int) -> onnxruntime.InferenceSession:
    options = onnxruntime.SessionOptions()
    options.intra_op_num_threads = threads
    options.enable_cpu_mem_arena = False  # give the memory back after each scan
    return onnxruntime.InferenceSession(str(path), options, providers=["CPUExecutionProvider"])
