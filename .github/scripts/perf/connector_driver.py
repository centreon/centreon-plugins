"""Run a plugin command N times through centreon_connector_perl.

Speaks the connector protocol of centreon-engine directly on the stdin and
stdout pipes of the connector (see connectors/common/src/parser.cc and
reporter.cc in centreon-collect), instead of reading the results back from its
debug log: every packet is a list of fields, each ended by a NUL byte, and the
packet is ended by 3 more NUL bytes.

  version query   0
  version reply   1, major, minor
  execute         2, command id, timeout, start time, command line
  execute reply   3, command id, executed (1 or 0), exit code, stderr, stdout
  quit            4

The checks are sent one at a time, each after the reply of the previous one,
so that their measurements do not overlap. The connector command, including
any wrapper such as valgrind, is given after '--'.

Exits with 1 when a check is not executed, ends in the UNKNOWN state (exit code
above 2), or gives another output than the first check.
"""

import argparse
import subprocess
import sys
import time
from typing import BinaryIO

PACKET_END = b"\0\0\0\0"


class ConnectorError(Exception):
    """The connector broke the protocol, or a check did not run as expected."""


def send(stdin: BinaryIO, *fields: str) -> None:
    stdin.write(b"\0".join(field.encode() for field in fields) + PACKET_END)
    stdin.flush()


def receive(stdout: BinaryIO, buffer: bytearray) -> list[str]:
    while (end := buffer.find(PACKET_END)) < 0:
        chunk = stdout.read1(65536)
        if not chunk:
            raise ConnectorError("the connector closed its output")
        buffer.extend(chunk)
    packet = bytes(buffer[:end])
    del buffer[: end + len(PACKET_END)]
    return packet.decode(errors="replace").split("\0")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--command", required=True, help="plugin command line, as centreon-engine would send it")
    parser.add_argument("--repeat", type=int, default=1, help="number of checks")
    parser.add_argument("--timeout", type=int, default=60, help="timeout of each check, in seconds")
    parser.add_argument("--output", help="file receiving the output of the first check")
    parser.add_argument("connector", nargs=argparse.REMAINDER, help="-- connector command")
    args = parser.parse_args()
    connector = args.connector[1:] if args.connector[:1] == ["--"] else args.connector
    if not connector:
        parser.error("the connector command is missing after '--'")

    process = subprocess.Popen(connector, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    assert process.stdin is not None and process.stdout is not None
    buffer = bytearray()
    try:
        send(process.stdin, "0")
        reply = receive(process.stdout, buffer)
        if reply[0] != "1":
            raise ConnectorError(f"unexpected reply to the version query: {reply}")

        reference = None
        for command_id in range(1, args.repeat + 1):
            send(process.stdin, "2", str(command_id), str(args.timeout), str(int(time.time())), args.command)
            reply = receive(process.stdout, buffer)
            if len(reply) != 6 or reply[0] != "3" or reply[1] != str(command_id):
                raise ConnectorError(f"unexpected reply to check {command_id}: {reply}")
            _, _, executed, exit_code, stderr, stdout = reply
            if executed != "1" or int(exit_code) > 2:
                raise ConnectorError(f"check {command_id} failed (executed {executed}, exit code {exit_code}): {stdout.strip()} {stderr.strip()}")
            if reference is None:
                reference = stdout
                if args.output:
                    with open(args.output, "w") as output:
                        output.write(stdout)
            elif stdout != reference:
                raise ConnectorError(f"check {command_id} gave another output than the first one: {stdout.strip()}")

        send(process.stdin, "4")
        process.stdin.close()
        process.wait(timeout=60)
    except (ConnectorError, subprocess.TimeoutExpired) as error:
        process.kill()
        process.wait()
        print(f"connector_driver: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
