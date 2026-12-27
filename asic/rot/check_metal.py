# SPDX-License-Identifier: Apache-2.0
"""Compare routed pin connectivity to the merged GDS, without transistor models."""
from collections import defaultdict
from pathlib import Path
import sys

import klayout.db as db


def extract(path):
    layout = db.Layout()
    layout.read(str(path))
    top = layout.top_cell()
    if abs(layout.dbu - 0.001) > 1e-12 or top.name != "quarc_rot_boot":
        raise ValueError(f"Unexpected {top.name} or units {layout.dbu}")
    extractor = db.LayoutToNetlist(top.name, layout.dbu)
    metals = {}
    previous = None
    for index, name in enumerate(("poly", "li1", "met1", "met2", "met3", "met4", "met5")):
        metal = db.Region(top.begin_shapes_rec(layout.layer(66 + index, 20)))
        # Top-level DEF port rectangles are exported on pin purpose 16.
        # Probe the entire terminal, including wires landing off center.
        if index > 1:
            metal += db.Region(top.shapes(layout.layer(66 + index, 16)))
        extractor.register(metal, name)
        extractor.connect(metal)
        metals[name] = metal
        if previous is not None:
            cuts = db.Region(top.begin_shapes_rec(layout.layer(65 + index, 44)))
            extractor.register(cuts, f"cut{index}")
            extractor.connect(previous, cuts)
            extractor.connect(cuts, metal)
        previous = metal
    extractor.extract_netlist()
    return extractor, metals


def main(base):
    extractor, metals = extract(base / "results/sky130hd/quarc_rot_boot/base/6_final.gds")
    by_name = defaultdict(set)
    by_cluster = defaultdict(set)
    pins = set()
    missing = []
    with (base / "metal_pins.tsv").open() as stream:
        for line in stream:
            name, pin, layer, x, y = line.split()
            pins.add(pin)
            net = extractor.probe_net(metals[layer], db.Point(int(x), int(y)))
            if net is None:
                missing.append((pin, layer, x, y))
                continue
            by_name[name].add(net.cluster_id)
            by_cluster[net.cluster_id].add(name)
    opens = [name for name, ids in by_name.items() if len(ids) != 1]
    shorts = [names for names in by_cluster.values() if len(names) != 1]
    print(f"{len(pins)} pins on {len(by_name)} routed nets")
    for kind, issues in (("missing metal", missing), ("opens", opens), ("shorts", shorts)):
        print(f"{len(issues)} {kind}", issues[:3])
    if "--sram" in sys.argv:
        required = {"clk0", "clk1", "csb0", "csb1", "web0", "vccd1", "vssd1"}
        for bus, width in (("din0", 32), ("dout0", 32), ("addr0", 9),
                           ("addr1", 9), ("wmask0", 4)):
            required.update(f"{bus}[{i}]" for i in range(width))
        absent = {f"u_image.u_storage.u_sram/{pin}" for pin in required} - pins
        if absent:
            sys.exit(f"Missing SRAM endpoints: {sorted(absent)}")
        print(f"Checked {len(required)} required SRAM pins")
    if missing or opens or shorts or not pins:
        sys.exit("Metal connectivity comparison failed")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
