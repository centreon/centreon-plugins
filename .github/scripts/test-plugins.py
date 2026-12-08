#!/usr/bin/env python3
import glob
import subprocess
import sys
import os
import json
import argparse
import re
import time


def try_command(cmd, error):
    return_obj = subprocess.run(cmd, shell=True, check=False)
    print(return_obj)
    if return_obj.returncode != 0:
        print(error)
        sys.exit(1)


def launch_snmp_sim():
    subprocess.run("useradd snmp", shell=True, check=False)
    # We don't want to quit if this fail because it often means the user already exist.

    # This folder is needed to launch snmp plugins".
    try_command(cmd="mkdir -p /var/lib/snmp/cert_indexes/",
                error="can't create /var/lib/snmp/cert_indexes/ dir")
    try_command(cmd="chown snmp:snmp -R /var/lib/snmp/cert_indexes/",
                error="can't set cert_indexes folder permissions")

    snmpsim_cmd = "snmpsim-command-responder --logging-method=null --agent-udpv4-endpoint=127.0.0.1:2024 --process-user=snmp --process-group=snmp --data-dir='./tests' &"
    try_command(cmd=snmpsim_cmd, error="Can't launch snmpsim daemon.")


# Infra guards (MON-217868): one broken runner/container used to fail every install silently.
INSTALL_TAIL_LINES = 40
INSTALL_RETRY_WAIT = 20
PREFLIGHT_WAITS = [15, 45]
MAX_CONSECUTIVE_INSTALL_FAILURES = 3


def run_logged(commands, logs_dir):
    # Run argv lists in order without a shell, stop at the first failure, log the output; return (status, output).
    status, output = 0, ""
    with open(f'{logs_dir}/test-plugins-installation.log', "a") as outfile:
        for argv in commands:
            result = subprocess.run(argv, check=False, stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, universal_newlines=True, errors="replace")
            outfile.write(" ".join(argv) + "\n" + result.stdout)
            status, output = result.returncode, result.stdout
            if status != 0:
                break
    return status, output


def describe(commands):
    return " && ".join(" ".join(argv) for argv in commands)


def print_tail(commands, output):
    print(f"--- last {INSTALL_TAIL_LINES} lines of: {describe(commands)}")
    for line in output.splitlines()[-INSTALL_TAIL_LINES:]:
        print(f"    {line}")
    print("---")


def refresh_commands(archi):
    if archi == "deb":
        return [["apt-get", "update"]]
    elif archi == "rpm":
        return [["dnf", "clean", "metadata"], ["dnf", "makecache"]]
    print(f"Unknown architecture, expected deb or rpm, got {archi}. Exiting.")
    exit(1)


def refresh_packet_manager(archi, logs_dir):
    # Preflight: fetch package metadata once per runner, with backoff.
    if archi == "deb":
        with open("/etc/apt/apt.conf.d/80-retries", "w") as conf:
            conf.write('Acquire::Retries "3";\n')
    commands = refresh_commands(archi)
    for attempt, wait in enumerate(PREFLIGHT_WAITS + [None], start=1):
        status, output = run_logged(commands, logs_dir)
        if status == 0:
            return 0
        print(f"Package metadata refresh failed (attempt {attempt}/{len(PREFLIGHT_WAITS) + 1}, status {status})")
        print_tail(commands, output)
        if wait is not None:
            time.sleep(wait)
    return status


def run_install(argv, archi, logs_dir):
    # Install with a single retry after a wait and a metadata refresh; show the error on final failure.
    commands = [argv]
    status, output = run_logged(commands, logs_dir)
    if status != 0:
        print(f"Install failed (status {status}), retrying once in {INSTALL_RETRY_WAIT}s: {describe(commands)}")
        time.sleep(INSTALL_RETRY_WAIT)
        run_logged(refresh_commands(archi), logs_dir)
        status, output = run_logged(commands, logs_dir)
        if status != 0:
            print_tail(commands, output)
    return status


def expand(pattern):
    # Shell-like glob: an unmatched pattern is passed as is, so apt/dnf report it.
    return sorted(glob.glob(pattern)) or [pattern]


# Install plugin, from local file if build is true, from repository if false.
# The globs below keep the name separator (_ for deb, - before the version for rpm): without it,
# centreon-plugin-operatingsystems-windows-snmp also matches the -rs collection package built
# alongside it, and apt/dnf would install both.
def install_plugin(plugin, archi, build, logs_dir, dependencies=None):
    if dependencies:
        for dep in dependencies:
            if archi == "deb":
                local_exists = len(glob.glob(f"./{dep.lower()}_*.deb")) > 0
            else:
                local_exists = len(glob.glob(f"./{dep}-[0-9]*.rpm")) > 0
            if local_exists:
                print(f"Installing test dependency {dep} for {plugin}")
                dep_status = install_plugin(dep, archi, True, logs_dir)
                if dep_status != 0:
                    print(f"Warning: failed to install test dependency {dep} for {plugin}")
    if archi == "deb":
        targets = expand(f"./{plugin.lower()}_*.deb") if build else [plugin.lower()]
        argv = ["apt", "install", "-o", "Binary::apt::APT::Keep-Downloaded-Packages=1;", "-y", "--allow-downgrades", *targets]
    elif archi == "rpm":
        targets = expand(f"./{plugin}-[0-9]*.rpm") if build else [plugin]
        argv = ["dnf", "install", "--setopt=keepcache=True", "-y", *targets]
    else:
        print(
            f"Unknown architecture, expected deb or rpm, got {archi}. Exiting.")
        exit(1)
    return run_install(argv, archi, logs_dir)


def install_with_breaker(plugin, archi, build, logs_dir, dependencies, consecutive_failures):
    # Returns (status, consecutive_failures, tripped): trips after N install failures in a row.
    status = install_plugin(plugin, archi, build, logs_dir, dependencies)
    consecutive_failures = consecutive_failures + 1 if status != 0 else 0
    return status, consecutive_failures, consecutive_failures >= MAX_CONSECUTIVE_INSTALL_FAILURES


def stop_snmpsim():
    command = "ps -ax | grep sn[m]psim-command-respond | awk '{print $1}' | xargs kill"
    subprocess.run(command, shell=True, check=False)

def get_plugin_modes(plugin_command):
    command = f"/usr/lib/centreon/plugins/{plugin_command} --list-mode"
    result = subprocess.run(command, shell=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
    modes = []
    in_modes_section = False
    if result.returncode == 3:
        for line in result.stdout.splitlines():
            if line.strip() == "Modes Available:":
                in_modes_section = True
                continue
            if in_modes_section:
                match = re.match(r"\s+(\w+)$", line)
                if match:
                    modes.append(match.group(1))
                elif line.strip() == "" or not line.startswith(" "):
                    break
    return modes

def test_plugin(plugin_name, plugin_command, plugin_perl_package, plugin_paths, logs_dir, reports_dir, skip_robot_tests, exclude_tags=None, include_tags=None):
    tests_path = []
    for path in plugin_paths:
        if os.path.exists(f"tests/{path}"):
            tests_path.append(f"tests/{path}")
    if len(tests_path) == 0 or skip_robot_tests:
        output_status = 3
        with open(f'{logs_dir}/test-plugins-help.log', "a") as outfile:
            print(
                f"No tests for {plugin_name}, checking it can be executed with --help")
            modes = get_plugin_modes(plugin_command)
            for mode in modes:
                command = f"/usr/lib/centreon/plugins/{plugin_command} --plugin={plugin_perl_package} --mode={mode} --help"
                status = (subprocess.run(command, shell=True, check=False,
                          stderr=subprocess.STDOUT, stdout=outfile)).returncode
                if status != 3:
                    print(f"Failed to get --help for {plugin_name} mode {mode}, output status : {status}")
                    output_status = status
        if output_status == 3:
            return 0
        else:
            print(
                f"Failed to get --help for {plugin_name}, output status : {output_status}")
            return output_status
    else:
        command = f"robot --exclude notauto"
        if exclude_tags:
            command += f" --exclude {exclude_tags}"
        if include_tags:
            command += f" --include {include_tags}"
        command += f" --variable CENTREON_PLUGINS:/usr/lib/centreon/plugins/{plugin_command} --outputdir /tmp/{plugin_name} {' '.join(tests_path)}"
        print(
            f"Running robot tests for {plugin_name} with command : {command}")
        robot_results = subprocess.run(
            command, shell=True, check=False).returncode
        if robot_results > 0:
            # if tests have failed, copy the log file to the reports folder that will be uploaded as artifact in CI.
            try:
                subprocess.run(
                    f"cp -r /tmp/{plugin_name} {reports_dir}", shell=True, check=False)
            except Exception as e:
                print(f"Error while copying robot results : {str(e)}")
        return robot_results


def remove_plugin(plugin, archi, logs_dir):
    with open(f'{logs_dir}/test-plugins-installation.log', "a") as outfile:
        if archi == "deb":
            command = f"export SUDO_FORCE_REMOVE=yes; apt -o 'Binary::apt::APT::Keep-Downloaded-Packages=1;' autoremove -y {plugin.lower()}"
            outfile.write(command + "\n")
            output_status = (subprocess.run(command, shell=True, check=False,
                             stderr=subprocess.STDOUT, stdout=outfile)).returncode
            # -o 'Binary::apt::APT::Keep-Downloaded-Packages=1;' is an option to force apt to keep the package in
            # /var/cache/apt/archives, so it do not re download them for every installation.
            # 'autoremove', contrary to 'remove' all dependancy while removing the original package.

        elif archi == "rpm":
            command = f"dnf remove --setopt=protected_packages= --setopt=keepcache=True -y {plugin}"
            outfile.write(command + "\n")
            output_status = (subprocess.run(command, shell=True, check=False,
                             stderr=subprocess.STDOUT, stdout=outfile)).returncode
        else:
            print(
                f"Unknown architecture, expected deb or rpm, got {archi}. Exiting.")
            exit(1)
    # Remove cache files
    tmp_files = glob.glob('/dev/shm/*')
    for file in tmp_files:
        try:
            os.remove(file)
        except Exception as e:
            print(f"Erreur while removing file {file} : {str(e)}")
    return output_status


if __name__ == '__main__':
    print("Starting program")

    parser = argparse.ArgumentParser(description='Test des plugins Centreon')
    parser.add_argument('--extension', required=True, type=str, choices=['deb', 'rpm'], help='Architecture (deb ou rpm)')
    parser.add_argument('--runner-id', type=int, help='ID du runner pour le test des plugins')
    parser.add_argument('--logs-dir', type=str, help='Répertoire des logs', default='/var/log')
    parser.add_argument('--reports-dir', type=str, help='Répertoire des rapports', default='reports')
    parser.add_argument('--skip-robot-tests', type=str, help='True to skip robot tests, default value: False', default='false')
    parser.add_argument('--exclude-tags', type=str, help='Robot tags to exclude', default='')
    parser.add_argument('--include-tags', type=str, help='Robot tags to include', default='')
    args = parser.parse_args()

    launch_snmp_sim()
    archi = args.extension  # expected either deb or rpm.
    logs_dir = args.logs_dir
    skip_robot_tests = args.skip_robot_tests.lower() == 'true'
    if args.runner_id:
        logs_dir = os.path.join(logs_dir, f"runner-{args.runner_id}")
    os.makedirs(logs_dir, exist_ok=True)
    reports_dir = args.reports_dir
    if args.runner_id:
        reports_dir = os.path.join(reports_dir, f"runner-{args.runner_id}")
    os.makedirs(reports_dir, exist_ok=True)
    script_name = sys.argv.pop(0)

    nb_plugins = 0
    error_install = 0
    error_tests = 0
    error_purge = 0
    list_plugin_error = set()

    if refresh_packet_manager(archi, logs_dir) != 0:
        print(f"::error::Infra: package metadata refresh failed {len(PREFLIGHT_WAITS) + 1} times on this runner ({archi}), no plugin tested")
        stop_snmpsim()
        exit(1)
    consecutive_failures = 0

    # create the directory to store logs if it does not exist.
    os.makedirs("reports", exist_ok=True)

    with open("plugins.json") as plugins_file:
        plugins = json.load(plugins_file)
        for plugin in plugins:
            if args.runner_id and plugins[plugin]["runner_id"] != args.runner_id:
                continue

            match = re.match(r"centreon-plugin-.*-rs$", plugin)
            if match:
                print("Skipping Rust collection plugin : ", plugin)
                continue

            print("Testing plugin : ", plugin)

            nb_plugins += 1

            test_deps = plugins[plugin].get("test_dependencies", [])
            tmp, consecutive_failures, tripped = install_with_breaker(
                plugin, archi, plugins[plugin]["build"], logs_dir, test_deps, consecutive_failures)
            if tmp > 0:
                error_install += 1
                list_plugin_error.add(plugin)
                if tripped:
                    print(f"::error::Infra: {consecutive_failures} consecutive plugin installs failed on this runner ({archi}), "
                          f"likely a package repository/network issue: stopping (see the install output above)")
                    break
            else:
                if plugins[plugin]["test"]:
                    tmp = test_plugin(plugin, plugins[plugin]["command"], plugins[plugin]["perl_package"], plugins[plugin]["paths"], logs_dir, reports_dir, skip_robot_tests, args.exclude_tags if args.exclude_tags else None, args.include_tags if args.include_tags else None)
                    if tmp > 0:
                        error_tests += 1
                        list_plugin_error.add(plugin)
            tmp = remove_plugin(plugin, archi, logs_dir)
            if tmp > 0:
                error_purge += 1
                list_plugin_error.add(plugin)

    print(f"{nb_plugins} plugins tested.\n      there was {error_install} installation error, {error_tests} test "
          f"errors, and {error_purge} removal error list of error : {list_plugin_error}", )

    stop_snmpsim()

    if error_install != 0 or error_tests != 0 or error_purge != 0:
        exit(1)
    exit(0)
