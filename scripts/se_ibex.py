"""Expose lowRISC's existing ResetAll option only in the SE host build."""
from pathlib import Path
import re
import sys

source = Path(sys.argv[1]).read_text()
for pattern, replacement in [
    (r"^  parameter bit +SecureIbex +=", r"  parameter bit QuarcResetAll = 1'b0,\n\g<0>"),
    (r"^  localparam bit +ResetAll += Lockstep;$",
     "  localparam bit ResetAll = Lockstep || QuarcResetAll;"),
]:
    source, count = re.subn(pattern, replacement, source, flags=re.MULTILINE)
    if count != 1:
        sys.exit("Ibex top changed. Review the SE reset configuration.")
Path(sys.argv[2]).write_text(source)
