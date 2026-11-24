"""Project-scoped Godot MCP tools for HLEIG's host renderer."""

import argparse
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from mcp.server.fastmcp import FastMCP


REPO = Path(__file__).resolve().parents[1]
PROJECT = REPO / "projects/ds_ignition/host-engine/godot"
EVIDENCE = REPO / "out/performance-reset-20261121"
SERVER = FastMCP("HLEIG Godot")
GODOT: Path


def run_godot(*arguments):
    result = subprocess.run(
        [str(GODOT), *arguments], cwd=PROJECT, capture_output=True,
        encoding="utf-8", errors="replace", timeout=45,
        creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
    )
    return {"ok": result.returncode == 0, "exit_code": result.returncode,
            "stdout": result.stdout.strip()[-6000:], "stderr": result.stderr.strip()[-6000:]}


@SERVER.tool()
def godot_info() -> dict:
    """Report the configured engine version, project and project rendering method."""
    version = run_godot("--version")
    settings = (PROJECT / "project.godot").read_text(encoding="utf-8-sig")
    method = next((line.partition("=")[2].strip('"') for line in settings.splitlines()
                   if line.startswith("renderer/rendering_method=")), None)
    return {"engine": str(GODOT), "project": str(PROJECT), "rendering_method": method,
            "version": version}


@SERVER.tool()
def list_godot_files() -> dict:
    """List Godot scripts, scenes and shaders in the configured HLEIG project."""
    files = []
    for suffix in ("*.gd", "*.tscn", "*.godot", "*.gdshader"):
        files.extend(path.relative_to(PROJECT).as_posix() for path in PROJECT.rglob(suffix)
                     if path.is_file() and ".godot" not in path.relative_to(PROJECT).parts)
    return {"files": sorted(files)[:200], "total": len(files)}


@SERVER.tool()
def check_godot_script(script: str = "verify_geometry.gd") -> dict:
    """Parse one .gd file in the configured project without running the script."""
    path = (PROJECT / script).resolve(strict=True)
    if not path.is_relative_to(PROJECT.resolve()) or path.suffix != ".gd" or not path.is_file():
        raise ValueError("Specify a .gd file inside the configured Godot project")
    resource = "res://" + path.relative_to(PROJECT.resolve()).as_posix()
    return run_godot("--headless", "--path", str(PROJECT), "--script", resource, "--check-only")


def evidence_directory(evidence, prefix):
    if Path(evidence).name != evidence or not evidence.startswith(f"godot-act13-{prefix}-"):
        raise ValueError(f"Specify the name of an Act 13 {prefix} evidence directory")
    directory = (EVIDENCE / evidence).resolve(strict=True)
    if directory.parent != EVIDENCE.resolve():
        raise ValueError("Evidence must be inside the configured evidence directory")
    return directory


def verify_import(script, *inputs):
    if not all(path.is_file() for path in inputs):
        raise ValueError("Missing original assets or their manifest")
    with TemporaryDirectory(prefix="hleig-godot-mcp-") as work:
        report = Path(work) / "godot-import.json"
        result = run_godot("--headless", "--path", str(PROJECT), "--script", f"res://{script}",
                           "--", *(str(path) for path in inputs), str(report))
        if result["ok"] and report.is_file():
            result["report"] = json.loads(report.read_text(encoding="utf-8"))
        else:
            result["ok"] = False
        return result


@SERVER.tool()
def verify_act13_geometry(evidence: str = "godot-act13-original-geometry-1124-r4") -> dict:
    """Run Godot's headless original geometry verification against a local evidence directory."""
    directory = evidence_directory(evidence, "original-geometry")
    return verify_import("verify_geometry.gd", directory / "act13-original-geometry.glb",
                         directory / "geometry-manifest.json")


@SERVER.tool()
def verify_act13_textures(evidence: str = "godot-act13-original-textures-1124-frame537") -> dict:
    """Check local Act 13 base DDS hashes, dimensions and original BC payloads in Godot."""
    directory = evidence_directory(evidence, "original-textures")
    return verify_import("verify_textures.gd", directory / "texture-manifest.json")


@SERVER.tool()
def verify_act13_world_rays(evidence: str = "godot-act13-world-rays-1124") -> dict:
    """Verify original ray endpoints, the recovered camera and scene lifetime in Godot."""
    directory = evidence_directory(evidence, "world-rays")
    return verify_import("verify_world_rays.gd", directory / "replay.json")


def main():
    global GODOT, EVIDENCE
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", type=Path, required=True)
    parser.add_argument("--evidence-root", type=Path, default=EVIDENCE,
                        help="Keep local calibration artifacts outside the Godot repository")
    args = parser.parse_args()
    GODOT = args.godot.resolve(strict=True)
    EVIDENCE = args.evidence_root.resolve()
    SERVER.run(transport="stdio")


if __name__ == "__main__":
    main()
