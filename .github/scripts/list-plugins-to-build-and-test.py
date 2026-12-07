#!/usr/bin/env python3

import json
import os
import re
import subprocess
import argparse
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('--common', required=True, type=str, help='Mode commun: lance le build de tous les plugins')
parser.add_argument('--max_runners', required=True, type=int, help='Nombre de runners maximum')
args = parser.parse_args()

common = True if args.common == "true" else False
max_runners = args.max_runners

list_plugins = {}
package_plugins = False
test_plugins = False
runner_id = 1
runner_id_max = False

PLACEHOLDER_SUMMARY = "Centreon Plugin"
SUMMARY_MAX_LENGTH = 80
POD_MAX_LENGTH = 2000
POD_CODE_MAX_DEPTH = 5
POD_DESCRIPTION = re.compile(r'^=head1 PLUGIN DESCRIPTION[ \t]*\n(.*?)(?=^=\w|\Z)', re.S | re.M)
POD_CODE = re.compile(r'[A-Z]<([^<>]*)>')


def summary_from_pod(plugin_source):
    """First sentence of the PLUGIN DESCRIPTION POD section, as a one-line package summary."""
    match = POD_DESCRIPTION.search(plugin_source.replace("\r\n", "\n"))
    if not match:
        return ""
    text = " ".join(match.group(1)[:POD_MAX_LENGTH].split())
    # nested codes such as C<B<x>> need one pass per level
    for _ in range(POD_CODE_MAX_DEPTH):
        text = POD_CODE.sub(r'\1', text)
    sentence = re.match(r'(.+?[.!?])(?=\s|$)', text)
    summary = sentence.group(1) if sentence else text
    if len(summary) > SUMMARY_MAX_LENGTH:
        # an enumeration or a parenthesis follows the subject: keep the subject only
        cuts = [i for i in (summary.find(': '), summary.find(' (')) if i > 0]
        if cuts:
            summary = summary[:min(cuts)]
    return summary.rstrip('.').strip()


def one_line(summary):
    """One line, and no "$": nfpm expands ${VAR} in the description from the job environment."""
    return " ".join(summary.replace("$", "").split())


def get_package_summary(packaging, plugin_files):
    """pkg_summary when it is a real one, else the plugin description, else the package name."""
    summary = one_line(str(packaging.get('pkg_summary') or ""))
    if summary and summary != PLACEHOLDER_SUMMARY:
        return summary
    for plugin_file in plugin_files:
        with open(plugin_file, encoding='utf-8', errors='replace') as pf:
            summary = one_line(summary_from_pod(pf.read()))
        if summary:
            return summary
    return packaging['pkg_name']


def add_package_info(packaging_file, build=True, test=True):
    global package_plugins, test_plugins, runner_id, runner_id_max, max_runners
    if build:
        package_plugins = True
    if test:
        test_plugins = True
    with open(packaging_file) as package_file:
        packaging = json.load(package_file)
        plugin_paths = []
        plugin_files = []
        plugin_package_name = ""
        for plugin_file in packaging['files']:
            if not (plugin_file.startswith("centreon") or plugin_file.startswith("example") or plugin_file.startswith("snmp_standard")):
                plugin_paths.append(plugin_file)
                if plugin_file.endswith("plugin.pm"):
                    plugin_file_path = Path(f"src/{plugin_file}")
                else:
                    plugin_file_path = Path(f"src/{plugin_file}/plugin.pm")
                if Path(plugin_file_path).exists():
                    plugin_files.append(plugin_file_path)
                    with open(plugin_file_path) as pf:
                        for line in pf:
                            if line.startswith("package "):
                                plugin_package_name = line.split()[1].replace(";", "")
                                break
        packaging_dir = Path(packaging_file).parent
        test_dependencies = []
        rpm_file = packaging_dir / 'rpm.json'
        if rpm_file.exists():
            packaging_base = os.path.realpath("packaging")
            rpm_file_real  = os.path.realpath(rpm_file)
            if os.path.commonpath([packaging_base, rpm_file_real]) != packaging_base:
                raise Exception("Invalid file path")
            fd = os.open(rpm_file_real, os.O_RDONLY | os.O_NOFOLLOW)
            with os.fdopen(fd) as rf:
                rpm_data = json.load(rf)
                test_dependencies = [dependency for dependency in rpm_data.get('dependencies', []) if dependency.lower().startswith('centreon-plugin-')]
        if packaging['pkg_name'] not in list_plugins:
            list_plugins[packaging['pkg_name']] = {
                "perl_package": plugin_package_name,
                "command": packaging['plugin_name'],
                "summary": get_package_summary(packaging, plugin_files),
                "paths": plugin_paths,
                "build": build,
                "test": test,
                "runner_id": runner_id,
                "test_dependencies": test_dependencies
            }
            if runner_id == max_runners:
                runner_id = 1
                runner_id_max = True
            else:
                runner_id += 1


def get_pack_from_path(path):
    cmd = ["grep", "-RIl", path, "packaging", "--include", "pkg.json"]
    res = subprocess.run(cmd, capture_output=True, text=True, check=False)
    return res.stdout.splitlines()


if __name__ == '__main__':
    if common:
        cmd = ["find", "packaging", "-type", "f", "-name", "pkg.json"]
        res = subprocess.run(cmd, capture_output=True, text=True, check=False)
        for filepath in res.stdout.strip().split('\n'):
            add_package_info(filepath)
    else:
        with open('packages_directories.json') as packages_directories_file:
            packages = json.load(packages_directories_file)
            for package in packages:
                add_package_info(package + "/pkg.json")

        with open('plugins_directories.json') as plugins_directories_file:
            plugins = json.load(plugins_directories_file)
            for plugin in plugins:
                plugin_path = plugin.removeprefix('src/')
                for pack_file in get_pack_from_path(plugin_path):
                    add_package_info(pack_file)

        with open('tests_directories.json') as tests_directories_file:
            tests = json.load(tests_directories_file)
            for test in tests:
                test_path = test.removeprefix('tests/')
                for pack_file in get_pack_from_path(test_path):
                    add_package_info(pack_file, False)

        # Collections are referenced by their full path in the pkg.json 'package_files' of the
        # package shipping them, so the path is matched as is.
        with open('collections_directories.json') as collections_directories_file:
            collections = json.load(collections_directories_file)
            for collection in collections:
                for pack_file in get_pack_from_path(collection):
                    add_package_info(pack_file)

    with open('plugins.json', 'w') as outfile:
        json.dump(list_plugins, outfile, indent=4)

print(package_plugins, test_plugins, max_runners if runner_id_max else runner_id - 1)