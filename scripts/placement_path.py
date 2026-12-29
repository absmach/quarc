# SPDX-License-Identifier: Apache-2.0
"""Explain a nextpnr ECP5 single-clock placement estimate, before routing.

Read nextpnr's one-line SDF arcs. Ignore asynchronous launches and loops.
With a placement log, require agreement with the placer's estimate.
Without a log, report the independent SDF estimate explicitly.
This diagnostic does not establish timing closure.
"""
import argparse
import json
from collections import Counter, defaultdict, deque
from pathlib import Path
import re


def maximum(triple):
    return int(triple.strip("()").split(":")[-1])


def placement_paths(lines, patterns, *, cell_delays=None, endpoints=None, launch=""):
    match_launch = re.compile(launch).match
    arcs = defaultdict(list)
    incoming = Counter()
    arrival = {}
    setup = {}
    instance = ""
    picoseconds = False
    for line in lines:
        line = line.strip()
        if line == "(TIMESCALE 1ps)":
            picoseconds = True
        elif line.startswith("(INSTANCE "):
            instance = line[10:-1] + "/"
        elif line.startswith(("(IOPATH ", "(INTERCONNECT ")):
            kind, src, dst, rise, fall = line.split()
            delay = max(maximum(rise), maximum(fall))
            if kind == "(IOPATH":
                dst = instance + dst
                if src.startswith("CLK"):
                    if match_launch(dst):
                        arrival[dst] = (delay, "", "launch")
                    continue
                src = instance + src
            arcs[src].append((dst, delay, kind[1:]))
            incoming[dst] += 1
        elif line.startswith("(SETUPHOLD "):
            fields = line.split()
            dst = instance + fields[2].rstrip(")")
            setup[dst] = max(setup.get(dst, 0), maximum(fields[-2]))
    if not picoseconds:
        raise ValueError("Expected nextpnr SDF in picoseconds")

    # Traverse the acyclic portion. Only propagate delays from clocked outputs.
    queue = deque(pin for pin in arcs if not incoming[pin])
    order = []
    while queue:
        src = queue.popleft()
        if cell_delays is not None:
            order.append(src)
        for dst, delay, kind in arcs.get(src, ()):
            if src in arrival:
                total = arrival[src][0] + delay
                if dst not in arrival or total > arrival[dst][0]:
                    arrival[dst] = (total, src, kind)
            incoming[dst] -= 1
            if not incoming[dst]:
                queue.append(dst)

    if cell_delays is not None:
        # Longest estimated register-to-register path through each cell.
        remaining = dict(setup)
        for pin in reversed(order):
            for dst, delay, _ in arcs.get(pin, ()):
                if dst in remaining:
                    remaining[pin] = max(remaining.get(pin, 0), delay + remaining[dst])
            if pin in remaining and pin in arrival:
                cell = pin.rsplit("/", 1)[0].replace("\\", "")
                score = arrival[pin][0] + remaining[pin]
                cell_delays[cell] = max(cell_delays.get(cell, 0), score)

    delays = {pin: arrival[pin][0] + delay for pin, delay in setup.items() if pin in arrival}
    if endpoints is not None:
        # Count each reachable setup pin once, attributed to its slowest launch.
        for pin, delay in delays.items():
            src = pin
            while arrival[src][1]:
                src = arrival[src][1]
            endpoints[pin] = (delay, src)

    def trace(pattern):
        match_pin = re.compile(pattern).match
        match = max(((delay, p) for p, delay in delays.items() if match_pin(p)), default=None)
        if match is None:
            raise ValueError(f"No clocked setup path matching {pattern!r}")
        total, pin = match
        path = [(total, "setup", pin)]
        while pin:
            delay, prev, kind = arrival[pin]
            path.append((delay, kind, pin))
            pin = prev
        return path[::-1]

    return trace(""), {pattern: trace(pattern) for pattern in patterns}


def longest_path(lines):
    return placement_paths(lines, ())[0]


def wire_delay(path):
    """Sum only interconnect increments in a cumulative SDF path."""
    return sum(b[0] - a[0] for a, b in zip(path, path[1:]) if b[1] == "INTERCONNECT")


def endpoint_locations(placed, path):
    """Report placement and source attributes without inferring RTL from cell names."""
    cells = json.loads(placed.read_bytes())["modules"]["top"]["cells"]
    for _, kind, pin in (path[0], path[-1]):
        name = pin.rsplit("/", 1)[0].replace("\\", "")
        if name not in cells:
            raise ValueError(f"Missing {kind} cell in placement: {name}")
        attrs = cells[name]["attributes"]
        yield kind, attrs["NEXTPNR_BEL"], attrs.get("src", "unknown")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sdf", type=Path)
    parser.add_argument("placement_log", type=Path, nargs="?",
                        help="require the SDF result to reproduce this placement estimate")
    parser.add_argument("--placed", type=Path,
                        help="report launch and capture sites and RTL sources from placed JSON")
    parser.add_argument("--launch", default="",
                        help="restrict SDF analysis to clocked outputs matching this regex")
    parser.add_argument("--endpoint", action="append", default=[],
                        help="also report the longest path with endpoint matching this regex")
    parser.add_argument("--budget-ps", type=int,
                        help="count clocked setup pins exceeding this period")
    args = parser.parse_args()
    if args.launch and args.placement_log:
        parser.error("A launch subset cannot be checked against the whole placement clock")
    if args.budget_ps is not None and args.budget_ps <= 0:
        parser.error("--budget-ps must be positive")
    endpoints = {} if args.budget_ps else None
    with args.sdf.open() as stream:
        path, selected = placement_paths(stream, args.endpoint, endpoints=endpoints, launch=args.launch)
    mhz = 1e6 / path[-1][0]
    if args.placement_log:
        clocks = re.findall(r"Estimated post-place max frequency for clock '([^']+)': ([\d.]+) MHz",
                            args.placement_log.read_text())
        if len(clocks) != 1 or abs(float(clocks[0][1]) - mhz) > 0.005:
            raise SystemExit(f"SDF estimate {mhz:.2f} MHz does not match placement {clocks}")
        print(f"Pre-route estimate for {clocks[0][0]} at {mhz:.2f} MHz")
    elif args.launch:
        print(f"Longest pre-route SDF path from {args.launch} is {path[-1][0]} ps")
    else:
        print(f"Independent pre-route SDF estimate {mhz:.2f} MHz (placement log unchecked)")
    if args.placed:
        for kind, site, src in endpoint_locations(args.placed, path):
            print(f"{kind} at {site} from {src}")
    for pattern, pins in selected.items():
        print(f"Endpoint {pattern}  {pins[-1][0]} ps  {pins[0][2]} to {pins[-1][2]}"
              f"  (interconnect {wire_delay(pins)} ps)")
    if endpoints is not None:
        for pattern in ["", *selected]:
            matches = re.compile(pattern).match
            delays = [delay for pin, (delay, _) in endpoints.items() if matches(pin)]
            late = sum(delay > args.budget_ps for delay in delays)
            print(f"{pattern or 'All'}  {late}/{len(delays)} clocked setup pins "
                  f"over {args.budget_ps} ps")
        launches = Counter(src for delay, src in endpoints.values() if delay > args.budget_ps)
        for src, count in launches.most_common(5):
            print(f"Longest path to {count} late pins starts at {src}")
    for delay, kind, pin in path:
        print(f"{delay:6d} ps  {kind:12} {pin}")
    wires = wire_delay(path)
    print(f"Estimated interconnect {wires} ps, cell arcs and setup {path[-1][0] - wires} ps")


if __name__ == "__main__":
    main()
