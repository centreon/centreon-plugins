#!/usr/bin/env python3
"""Merge partial-matrix JSONs into final RPM and DEB CI matrices.

Reads the partial-matrix JSON files produced by check-official-repos.py and
generates flat include-only matrices written to GITHUB_OUTPUT (or printed to
stdout when GITHUB_OUTPUT is not set, useful for local debugging).

Optionally filters out packages already present in the Centreon repository
(pulp, packages.centreon.com) at the expected version.

Usage:
    # CI (after all check-official-repos jobs)
    python3 generate-matrices.py \\
        --partial-matrices-dir official-repos/ \\
        --repository-url https://packages.centreon.com \\
        .github/packaging/cpan-libraries.json

    # Local debug (no filtering, cpanm used for version info if available)
    python3 generate-matrices.py .github/packaging/cpan-libraries.json
"""

import argparse
import json
import os
import re
import shutil
import sys

from cpan_matrix_lib import (
    RPM_DEFAULTS,
    DEB_DEFAULTS,
    RPM_DISTRIB_INCLUDES,
    DEB_BUILD_NAME_INCLUDES,
    RPM_DISTRIBS,
    DEB_IMAGE_TO_CHECK_DISTRIB,
    DEB_CHECK_DISTRIB_TO_BUILD_NAMES,
    RPM_DEFAULT_BUILD_DISTRIBS,
    DEB_DEFAULT_BUILD_NAMES,
    csv_split,
    extras_from_partials,
    get_cpanm_infos,
    dist_to_deb_package,
    get_centreon_rpm_published,
    get_centreon_deb_published,
    published_matches,
)


def merge_matrices(partial_matrices_dir, libraries, repository_url=None, stability="unstable",
                   custom_libraries=()):
    """Return (rpm_matrix, deb_matrix, custom_workflows).

    rpm_matrix and deb_matrix are dicts with an 'include' list each: flat include-only
    matrices, one entry per (lib, distrib/build_name) combination that actually needs
    to be built. No 2D cross-product, no excludes.

    custom_workflows maps each custom library workflow to {build, version, revision, distribs}:
    distribs lists the distribs lacking the expected version, build is "true" when it is not empty.
    """
    # Map stability to the actual repo channel: stable → stable, testing → testing, anything else → unstable
    repo_stability = stability if stability in ("stable", "testing") else "unstable"

    rpm_partials = {}  # distrib      → partial matrix data
    deb_partials = {}  # check_distrib → partial matrix data

    if partial_matrices_dir and os.path.isdir(partial_matrices_dir):
        for fname in sorted(os.listdir(partial_matrices_dir)):
            if not re.match(r'^partial-matrix-[\w-]+\.json$', fname):
                continue
            base_real = os.path.realpath(partial_matrices_dir)
            target_real = os.path.realpath(os.path.join(partial_matrices_dir, fname))
            if os.path.commonpath([base_real, target_real]) != base_real:
                raise Exception("Invalid file path")
            fd = os.open(target_real, os.O_RDONLY | os.O_NOFOLLOW)
            with os.fdopen(fd) as f:
                data = json.load(f)
            ptype   = data.get("type", "")
            distrib = data.get("distrib", "")
            if ptype == "rpm":
                rpm_partials[distrib] = data
                print(f"  Loaded RPM partial for {distrib}: {len(data.get('names', []))} libs to build",
                      file=sys.stderr)
            elif ptype == "deb":
                deb_partials[distrib] = data
                print(f"  Loaded DEB partial for {distrib}: {len(data.get('names', []))} libs to build",
                      file=sys.stderr)

    have_partials    = bool(rpm_partials or deb_partials)
    rpm_lib_extras   = extras_from_partials(rpm_partials)  # distrib      → {name → extras}
    deb_lib_extras   = extras_from_partials(deb_partials)  # check_distrib → {name → extras}
    # Distrib metadata (family, suffix) from parse-distrib action outputs, carried in partial JSONs
    deb_distrib_meta = {
        d: {"family": data.get("family", "debian"), "suffix": data.get("suffix", "")}
        for d, data in deb_partials.items()
    }
    # Pre-compute name sets for O(1) membership tests in the matrix loops below
    rpm_names_by_distrib = {d: set(data.get("names", [])) for d, data in rpm_partials.items()}
    deb_names_by_distrib = {d: set(data.get("names", [])) for d, data in deb_partials.items()}

    # When no partial matrices are available (local debug), call cpanm directly
    # to populate cpan_version / cpan_dist_name if cpanm is installed.
    if not have_partials and shutil.which("cpanm"):
        all_names = [lib["name"] for lib in libraries if "rpm" in lib or "deb" in lib]
        print(f"No partial matrices — fetching CPAN info for {len(all_names)} libs…",
              file=sys.stderr)
        cpanm_extras = {
            name: {"cpan_dist_name": d, "cpan_version": v}
            for name, (d, v) in get_cpanm_infos(all_names).items()
        }
        for distrib in RPM_DISTRIBS:
            rpm_lib_extras.setdefault(distrib, {}).update(cpanm_extras)
        for check_distrib in DEB_CHECK_DISTRIB_TO_BUILD_NAMES:
            deb_lib_extras.setdefault(check_distrib, {}).update(cpanm_extras)

    # Optionally query Centreon repository. Release/hotfix (testing) builds are compared with
    # stable: testing is re-filled at each delivery, and an unchanged (version, revision) must
    # never be delivered again to testing-release, testing-hotfix or stable.
    lookup_stability = "stable" if repo_stability == "testing" else repo_stability
    rpm_published: dict = {}  # distrib → {package_name: {(version, revision)}}
    deb_published: dict = {}  # (check_distrib, arch) → {pkg_name: {(version, revision)}}
    if repository_url:
        print(f"Checking Centreon {lookup_stability} repository…", file=sys.stderr)
        for distrib in RPM_DISTRIBS:
            rpm_published[distrib] = get_centreon_rpm_published(repository_url, distrib, lookup_stability)
            print(f"  RPM {distrib}: {len(rpm_published[distrib])} packages in {lookup_stability}", file=sys.stderr)
        seen: set = set()
        for bn_entry in DEB_BUILD_NAME_INCLUDES:
            check_distrib = DEB_IMAGE_TO_CHECK_DISTRIB[bn_entry["image"]]
            arch          = bn_entry.get("arch", "amd64")
            key           = (check_distrib, arch)
            if key not in seen:
                seen.add(key)
                family = deb_distrib_meta.get(check_distrib, {}).get("family", "debian")
                deb_published[key] = get_centreon_deb_published(
                    repository_url, check_distrib, lookup_stability, arch, family=family,
                )
                print(f"  DEB {check_distrib} {arch}: {len(deb_published[key])} packages in {lookup_stability}",
                      file=sys.stderr)

    # ── RPM matrix ────────────────────────────────────────────────────────────
    rpm_includes = []
    for lib in libraries:
        if "rpm" not in lib:
            continue
        name = lib["name"]
        rpm  = lib["rpm"]
        build_distribs = csv_split(rpm.get("build_distribs", RPM_DEFAULT_BUILD_DISTRIBS))
        for distrib_entry in RPM_DISTRIB_INCLUDES:
            distrib = distrib_entry["distrib"]
            if distrib not in build_distribs:
                continue
            if have_partials:
                if distrib in rpm_names_by_distrib:
                    if name not in rpm_names_by_distrib[distrib]:
                        print(f"  Skip RPM {name}/{distrib}: already in official repo", file=sys.stderr)
                        continue
                else:
                    print(f"  WARNING: no partial for RPM {distrib}, including {name}", file=sys.stderr)
            extras         = rpm_lib_extras.get(distrib, {}).get(name, {})
            cpan_version   = extras.get("cpan_version",   "")
            cpan_dist_name = extras.get("cpan_dist_name", "")
            if repository_url and cpan_dist_name:
                published = rpm_published.get(distrib, {}).get(f"perl-{cpan_dist_name}")
                required  = rpm.get("version", "") or cpan_version
                revision  = rpm.get("revision", RPM_DEFAULTS["revision"])
                if published and published_matches(published, required, revision):
                    print(f"  Skip RPM {name}/{distrib}: Centreon {lookup_stability} has v{required}-{revision}",
                          file=sys.stderr)
                    continue
            rpm_includes.append({**RPM_DEFAULTS, **distrib_entry, "name": name,
                                  "cpan_version": cpan_version,
                                  **{k: v for k, v in rpm.items() if k != "build_distribs"}})

    # ── DEB matrix ────────────────────────────────────────────────────────────
    deb_includes = []
    for lib in libraries:
        if "deb" not in lib:
            continue
        name = lib["name"]
        deb  = lib["deb"]
        build_names = csv_split(deb.get("build_names", DEB_DEFAULT_BUILD_NAMES))
        for bn_entry in DEB_BUILD_NAME_INCLUDES:
            build_name    = bn_entry["build_name"]
            check_distrib = DEB_IMAGE_TO_CHECK_DISTRIB.get(bn_entry["image"], "")
            if build_name not in build_names:
                continue
            if have_partials:
                if check_distrib in deb_names_by_distrib:
                    if name not in deb_names_by_distrib[check_distrib]:
                        print(f"  Skip DEB {name}/{build_name}: already in official repo", file=sys.stderr)
                        continue
                else:
                    print(f"  WARNING: no partial for DEB {check_distrib}, including {name}/{build_name}",
                          file=sys.stderr)
            extras         = deb_lib_extras.get(check_distrib, {}).get(name, {})
            cpan_version   = extras.get("cpan_version",   "")
            cpan_dist_name = extras.get("cpan_dist_name", "")
            if repository_url and cpan_dist_name:
                arch           = bn_entry.get("arch", "amd64")
                pkg_name  = dist_to_deb_package(cpan_dist_name)
                published = deb_published.get((check_distrib, arch), {}).get(pkg_name)
                required  = deb.get("version", "") or cpan_version
                revision  = deb.get("revision", DEB_DEFAULTS["revision"])
                if published and published_matches(published, required, revision):
                    print(f"  Skip DEB {name}/{build_name}: Centreon {lookup_stability} has v{required}-{revision}",
                          file=sys.stderr)
                    continue
            deb_includes.append({**DEB_DEFAULTS, **bn_entry, "name": name,
                                  "cpan_version": cpan_version,
                                  **{k: v for k, v in deb.items() if k != "build_names"}})

    # ── Custom libraries (packaged by their own reusable workflow) ────────────
    # Built when, for at least one distrib, the version is neither in the official repos
    # (custom_found of the partial matrix) nor in the Centreon repository.
    deb_check_distribs = sorted({DEB_IMAGE_TO_CHECK_DISTRIB[e["image"]] for e in DEB_BUILD_NAME_INCLUDES})
    custom_workflows = {}
    for lib in custom_libraries:
        name     = lib["name"]
        workflow = lib["workflow"]
        version  = lib["version"]
        revision = lib["revision"]
        missing  = []
        for pkg_type, distribs, partials, published_by_distrib in (
            ("rpm", RPM_DISTRIBS, rpm_partials,
             {d: rpm_published.get(d, {}) for d in RPM_DISTRIBS}),
            ("deb", deb_check_distribs, deb_partials,
             {d: deb_published.get((d, "amd64"), {}) for d in deb_check_distribs}),
        ):
            pkg_config = lib.get(pkg_type)
            if not pkg_config:
                continue
            if pkg_config.get("ignore_revision") == "true":
                required_revision = None
            elif stability not in ("unstable", "canary") and "release_revision" in pkg_config:
                # Revision used to build the package outside unstable and canary
                required_revision = pkg_config["release_revision"]
            else:
                required_revision = revision
            for distrib in distribs:
                if workflow in partials.get(distrib, {}).get("custom_found", []):
                    continue
                published = published_by_distrib[distrib].get(pkg_config["package"], set())
                if not published_matches(published, version, required_revision):
                    missing.append(distrib)
        build = bool(missing)
        if build:
            print(f"  Build {name} ({workflow}): v{version}-{revision} missing for {', '.join(missing)}",
                  file=sys.stderr)
        else:
            print(f"  Skip {name} ({workflow}): official repos or Centreon {lookup_stability} have v{version}",
                  file=sys.stderr)
        custom_workflows[workflow] = {
            "build": "true" if build else "false",
            "version": version,
            "revision": revision,
            "distribs": missing,
        }

    return {"include": rpm_includes}, {"include": deb_includes}, custom_workflows


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("json_file", help="Path to cpan-libraries.json")
    parser.add_argument(
        "--partial-matrices-dir", metavar="DIR",
        help="Directory containing the partial-matrix JSON files produced by "
             "check-official-repos.py. When absent, matrices are generated without "
             "official-repo filtering (useful for local debugging).",
    )
    parser.add_argument(
        "--repository-url", metavar="URL",
        help="Base URL of the public Centreon package repository (pulp, "
             "e.g. https://packages.centreon.com). When provided, packages already "
             "present in the Centreon repository at the expected version are "
             "skipped (not rebuilt).",
    )
    parser.add_argument(
        "--stability", metavar="STABILITY", default="unstable",
        help="Stability from the CI environment (stable, testing, unstable, canary, …). "
             "Mapped to the repo channel: stable → stable, testing → testing, "
             "anything else → unstable.",
    )
    args = parser.parse_args()

    with open(args.json_file) as f:
        data = json.load(f)

    rpm_matrix, deb_matrix, custom_workflows = merge_matrices(
        args.partial_matrices_dir, data["libraries"],
        repository_url=args.repository_url,
        stability=args.stability,
        custom_libraries=data.get("custom_libraries", []),
    )

    # Distribs with at least one package to build: downstream jobs only run for these
    rpm_distribs = sorted({e["distrib"] for e in rpm_matrix["include"]})
    deb_distribs = sorted({e["distrib"] for e in deb_matrix["include"]})
    outputs = {
        "matrix_rpm": rpm_matrix,
        "matrix_deb": deb_matrix,
        "rpm_distribs": rpm_distribs,
        "deb_distribs": deb_distribs,
        "distribs": rpm_distribs + deb_distribs,
        "custom_workflows": custom_workflows,
    }

    github_output = os.environ.get("GITHUB_OUTPUT", "")
    if github_output:
        with open(github_output, "a") as f:
            for key, value in outputs.items():
                f.write(f"{key}={json.dumps(value)}\n")
    else:
        for key, value in outputs.items():
            print(f"=== {key} ===")
            print(json.dumps(value, indent=2))


if __name__ == "__main__":
    main()
