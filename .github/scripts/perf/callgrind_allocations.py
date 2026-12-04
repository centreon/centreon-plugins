"""Print the number of heap allocations recorded in a callgrind profile.

Counts the calls to the C allocation functions, which is what DHAT counts as
blocks. Used where DHAT cannot isolate a part of the run: callgrind can reset
its counters at a given function (--zero-before), DHAT cannot, and a forked
child inherits the counters of its parent.
"""

import re
import sys

ALLOCATION_FUNCTIONS = {"malloc", "calloc", "realloc", "memalign", "posix_memalign", "aligned_alloc", "valloc"}
# fn=(12) name, cfn=(12) or cfn=(12) name: the name is given once per id
NAME_LINE = re.compile(r"^c?fn=\((\d+)\)(?: (.*))?$")


def count_allocations(path: str) -> int:
    names: dict[str, str] = {}
    called = ""
    total = 0
    with open(path) as profile:
        for line in profile:
            if line.startswith("cfn="):
                match = NAME_LINE.match(line.rstrip("\n"))
                if match:
                    function_id, name = match.groups()
                    if name:
                        names[function_id] = name
                    called = names.get(function_id, "")
            elif line.startswith("fn="):
                match = NAME_LINE.match(line.rstrip("\n"))
                if match and match.group(2):
                    names[match.group(1)] = match.group(2)
            elif line.startswith("calls="):
                if called.split("'")[0] in ALLOCATION_FUNCTIONS:
                    total += int(line[len("calls=") :].split()[0])
    return total


if __name__ == "__main__":
    print(count_allocations(sys.argv[1]))
