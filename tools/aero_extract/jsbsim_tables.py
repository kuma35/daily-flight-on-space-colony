"""Parse the aerodynamic tables of a JSBSim F-16 file (FlightGear) for cross-checking (read only).

JP: FlightGear の F-16(JSBSim。GPLv2)の空力表を読む(2026-11-30)。**照合の検査のためだけ**に、実行時に読む。
数値は、このリポジトリに写さない(GPL。`SPECS/aircraft-types.md`)。表の形式は、TP-1538 の表と同じ(行 = 迎角、列 = 横滑り、dh などの条件ごと)。
"""
import re
import xml.etree.ElementTree as ET


def _floats(text):
    return [float(x) for x in text.split()]


def parse_tables(path):
    """Return {table_name: {"cols": [...], "rows": [alpha...], "data": {breakpoint or None: [[...]]}}}."""
    root = ET.parse(path).getroot()
    out = {}
    for tb in root.iter("table"):
        name = tb.get("name")
        if not name:
            continue
        ivars = tb.findall("independentVar")
        lookups = [v.get("lookup") for v in ivars]
        datas = tb.findall("tableData")
        entry = {"lookups": lookups, "vars": [(v.text or "").strip() for v in ivars], "data": {}}
        for td in datas:
            bp = td.get("breakPoint")
            nums = [ln.split() for ln in (td.text or "").strip().splitlines() if ln.strip()]
            if "column" in lookups:
                cols = [float(x) for x in nums[0]]
                rows = []
                mat = []
                for ln in nums[1:]:
                    f = [float(x) for x in ln]
                    rows.append(f[0])
                    mat.append(f[1:])
                entry["cols"] = cols
                entry["rows"] = rows
                entry["data"][float(bp) if bp is not None else None] = mat
            else:
                pairs = [[float(x) for x in ln] for ln in nums]
                entry["rows"] = [p[0] for p in pairs]
                entry["data"][None] = [[p[1]] for p in pairs]
        out[name] = entry
    return out


if __name__ == "__main__":
    import sys
    t = parse_tables(sys.argv[1])
    for k, v in t.items():
        print(k, v["vars"], "rows", len(v.get("rows", [])), "cols", len(v.get("cols", [])), "bp", sorted(b for b in v["data"] if b is not None))
