# SPDX-License-Identifier: Apache-2.0
"""Generate the FIPS 204 NTT roots in ordinary residue representation."""
from pathlib import Path

roots = [pow(1753, int(f"{i:08b}"[::-1], 2), 8380417) for i in range(256)]
Path("rtl/crypto/mldsa_zetas.mem").write_text("".join(f"{r:06x}\n" for r in roots))
