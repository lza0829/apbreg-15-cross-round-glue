# -*- coding: utf-8 -*-
"""跑 iverilog 仿真与 yosys 综合；解析相位节拍与锁存告警。"""
from __future__ import annotations

import re
import shutil
import subprocess
import tempfile
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from .catalog import BRIDGES, CASES, REGISTERS


@dataclass
class RunStats:
    sim_count: int = 0
    synth_count: int = 0
    case_count: int = 0
    process_faults: int = 0
    last_sim_ms: float = 0.0
    last_synth_ms: float = 0.0
    history: list[dict[str, Any]] = field(default_factory=list)


_PHASE = {"0": "空闲", "1": "建立", "2": "访问"}


class BridgeWorkspace:
    def __init__(self, root: Path):
        self.root = Path(root)
        self.rtl = self.root / "rtl"
        self.tb = self.root / "tb"
        self.synth_dir = self.root / "synth"
        self.stats = RunStats()
        self._last_sim: dict[str, Any] | None = None
        self._last_synth: dict[str, Any] | None = None
        self._iverilog = shutil.which("iverilog")
        self._vvp = shutil.which("vvp")
        self._yosys = shutil.which("yosys")

    def catalog_view(self) -> dict[str, Any]:
        return {
            "桥口": BRIDGES,
            "字格": REGISTERS,
            "说明": "四档桥口与十六字格映像可供工况核对。",
        }

    def tool_status(self) -> dict[str, Any]:
        return {
            "仿真器": bool(self._iverilog and self._vvp),
            "综合器": bool(self._yosys),
            "说明": "缺工具时门槛记为未过，须在容器内安装工具链。",
        }

    def _parse_rows(self, log: str) -> list[dict[str, Any]]:
        rows = []
        pat = re.compile(
            r"ROW\s+(\d+)\s+sel=(\d+)\s+en=(\d+)\s+wr=(\d+)\s+rdy=(\d+)\s+err=(\d+)\s+"
            r"ph=(\d+)\s+addr=([0-9a-fA-F]+)\s+wdata=([0-9a-fA-F]+)\s+rdata=([0-9a-fA-F]+)\s+"
            r"strb=([0-9a-fA-F]+)\s+id=([0-9a-fA-F]+)\s+ve=([0-9a-fA-F]+)\s+st=([0-9a-fA-F]+)\s+"
            r"ct=([0-9a-fA-F]+)\s+d0=([0-9a-fA-F]+)\s+d1=([0-9a-fA-F]+)\s+cn=([0-9a-fA-F]+)\s+"
            r"fl=([0-9a-fA-F]+)\s+sh=([0-9a-fA-F]+)\s+mg=([0-9a-fA-F]+)"
        )
        for m in pat.finditer(log):
            ph = m.group(7)
            rows.append(
                {
                    "序号": int(m.group(1)),
                    "选通": "是" if m.group(2) == "1" else "否",
                    "访问使能": "是" if m.group(3) == "1" else "否",
                    "写向": "是" if m.group(4) == "1" else "否",
                    "齐拍": "是" if m.group(5) == "1" else "否",
                    "拒写": "是" if m.group(6) == "1" else "否",
                    "相位": _PHASE.get(ph, ph),
                    "址字": m.group(8).upper(),
                    "写数": m.group(9).upper(),
                    "读数": m.group(10).upper(),
                    "字节掩": m.group(11).upper(),
                    "身份字": m.group(12).upper(),
                    "版本字": m.group(13).upper(),
                    "状态字": m.group(14).upper(),
                    "控制字": m.group(15).upper(),
                    "数据甲": m.group(16).upper(),
                    "数据乙": m.group(17).upper(),
                    "事务计数": m.group(18).upper(),
                    "事件标志": m.group(19).upper(),
                    "数据影子": m.group(20).upper(),
                    "魔术字": m.group(21).upper(),
                }
            )
        return rows

    def bridge_view(self) -> dict[str, Any]:
        sim = self._last_sim or {}
        last = (sim.get("节拍") or [None])[-1] if sim.get("节拍") else None
        return {
            "最近节拍": last,
            "仿真通过": bool(sim.get("通过")),
            "失败条数": int(sim.get("失败条数") or 0),
            "说明": "桥口当前由最近一笔仿真节拍反映；未跑仿真则暂空。",
        }

    def regs_view(self) -> dict[str, Any]:
        sim = self._last_sim or {}
        return {
            "映像": [
                {"名称": "身份字", "值": sim.get("末态身份") or "—"},
                {"名称": "版本字", "值": sim.get("末态版本") or "—"},
                {"名称": "状态字", "值": sim.get("末态状态") or "—"},
                {"名称": "控制字", "值": sim.get("末态控制") or "—"},
                {"名称": "数据甲", "值": sim.get("末态数据甲") or "—"},
                {"名称": "数据乙", "值": sim.get("末态数据乙") or "—"},
                {"名称": "事务计数", "值": sim.get("末态计数") or "—"},
                {"名称": "事件标志", "值": sim.get("末态标志") or "—"},
                {"名称": "数据影子", "值": sim.get("末态影子") or "—"},
                {"名称": "魔术字", "值": sim.get("末态魔术") or "—"},
            ],
            "齐拍": sim.get("末态齐拍") or "—",
            "拒写": sim.get("末态拒写") or "—",
            "说明": "字格映像取自最近仿真末态。",
        }

    def wave_view(self) -> dict[str, Any]:
        sim = self._last_sim or {}
        return {
            "节拍": sim.get("节拍") or [],
            "摘要": sim.get("日志摘要") or "尚未仿真",
            "通过": bool(sim.get("通过")),
        }

    def _empty_sim(self, ms: float, summary: str) -> dict[str, Any]:
        return {
            "通过": False,
            "失败条数": 1,
            "耗时毫秒": round(ms, 2),
            "节拍": [],
            "日志摘要": summary,
            "末态身份": None,
            "末态版本": None,
            "末态状态": None,
            "末态控制": None,
            "末态数据甲": None,
            "末态数据乙": None,
            "末态计数": None,
            "末态标志": None,
            "末态影子": None,
            "末态魔术": None,
            "末态齐拍": None,
            "末态拒写": None,
        }

    def run_sim(self) -> dict[str, Any]:
        t0 = time.perf_counter()
        if not (self._iverilog and self._vvp):
            self.stats.process_faults += 1
            self.stats.sim_count += 1
            ms = (time.perf_counter() - t0) * 1000
            self.stats.last_sim_ms = ms
            out = self._empty_sim(ms, "未找到仿真器，无法跑波形对拍")
            self._last_sim = out
            self.stats.history.append(
                {"时间": time.strftime("%Y-%m-%d %H:%M:%S"), "动作": "仿真", "结果": "未过"}
            )
            return out

        with tempfile.TemporaryDirectory(prefix="apbreg-sim-") as td:
            out_vvp = Path(td) / "tb.vvp"
            cmd_c = [
                self._iverilog,
                "-g2012",
                "-o",
                str(out_vvp),
                str(self.rtl / "apb_reg_slave.v"),
                str(self.rtl / "apb_reg_top.v"),
                str(self.tb / "tb_apb_reg.v"),
            ]
            try:
                c = subprocess.run(cmd_c, capture_output=True, text=True, timeout=120)
                if c.returncode != 0:
                    raise RuntimeError((c.stdout or "") + (c.stderr or ""))
                r = subprocess.run([self._vvp, str(out_vvp)], capture_output=True, text=True, timeout=120)
                log = (r.stdout or "") + (r.stderr or "")
            except Exception as ex:  # noqa: BLE001
                self.stats.process_faults += 1
                ms = (time.perf_counter() - t0) * 1000
                self.stats.last_sim_ms = ms
                self.stats.sim_count += 1
                out = self._empty_sim(ms, f"仿真异常: {ex}")
                self._last_sim = out
                return out

        rows = self._parse_rows(log)
        fail_n = 0
        mfail = re.search(r"FAIL\s+count=(\d+)", log)
        if mfail:
            fail_n = int(mfail.group(1))
        elif "PASS all" not in log:
            fail_n = max(1, len(re.findall(r"^FAIL", log, re.M)))
        last = rows[-1] if rows else None
        ms = (time.perf_counter() - t0) * 1000
        self.stats.last_sim_ms = ms
        self.stats.sim_count += 1
        out = {
            "通过": fail_n == 0 and "PASS all" in log,
            "失败条数": fail_n,
            "耗时毫秒": round(ms, 2),
            "节拍": rows[-100:],
            "日志摘要": "仿真通过，断言全部成立" if fail_n == 0 and "PASS all" in log else f"仿真未过，失败 {fail_n} 条",
            "末态身份": last["身份字"] if last else None,
            "末态版本": last["版本字"] if last else None,
            "末态状态": last["状态字"] if last else None,
            "末态控制": last["控制字"] if last else None,
            "末态数据甲": last["数据甲"] if last else None,
            "末态数据乙": last["数据乙"] if last else None,
            "末态计数": last["事务计数"] if last else None,
            "末态标志": last["事件标志"] if last else None,
            "末态影子": last["数据影子"] if last else None,
            "末态魔术": last["魔术字"] if last else None,
            "末态齐拍": last["齐拍"] if last else None,
            "末态拒写": last["拒写"] if last else None,
        }
        self._last_sim = out
        self.stats.history.append(
            {
                "时间": time.strftime("%Y-%m-%d %H:%M:%S"),
                "动作": "仿真",
                "结果": "通过" if out["通过"] else "未过",
            }
        )
        return out

    def run_synth(self) -> dict[str, Any]:
        t0 = time.perf_counter()
        if not self._yosys:
            self.stats.process_faults += 1
            self.stats.synth_count += 1
            ms = (time.perf_counter() - t0) * 1000
            self.stats.last_synth_ms = ms
            out = {"通过": False, "锁存告警": 1, "耗时毫秒": round(ms, 2), "说明": "未找到综合器"}
            self._last_synth = out
            return out

        script = self.synth_dir / "check_latches.ys"
        try:
            r = subprocess.run(
                [self._yosys, "-s", str(script)],
                cwd=str(self.synth_dir),
                capture_output=True,
                text=True,
                timeout=180,
            )
            log = (r.stdout or "") + (r.stderr or "")
            if r.returncode != 0:
                raise RuntimeError(log)
        except Exception as ex:  # noqa: BLE001
            self.stats.process_faults += 1
            ms = (time.perf_counter() - t0) * 1000
            self.stats.last_synth_ms = ms
            self.stats.synth_count += 1
            out = {
                "通过": False,
                "锁存告警": 1,
                "耗时毫秒": round(ms, 2),
                "说明": f"综合异常: {ex}",
            }
            self._last_synth = out
            return out

        latch_n = len(re.findall(r"(?i)inferred latch|latch inferred", log))
        ms = (time.perf_counter() - t0) * 1000
        self.stats.last_synth_ms = ms
        self.stats.synth_count += 1
        out = {
            "通过": latch_n == 0,
            "锁存告警": latch_n,
            "耗时毫秒": round(ms, 2),
            "说明": "综合完成，未推断锁存" if latch_n == 0 else f"综合发现锁存相关告警 {latch_n}",
        }
        self._last_synth = out
        self.stats.history.append(
            {
                "时间": time.strftime("%Y-%m-%d %H:%M:%S"),
                "动作": "综合",
                "结果": "通过" if out["通过"] else "未过",
            }
        )
        return out

    def run_case(self, code: str) -> dict[str, Any]:
        meta = next((c for c in CASES if c["编号"] == code), None)
        if not meta:
            raise ValueError(f"未知用例编号：{code}")
        self.stats.case_count += 1
        if code == "C20":
            synth = self.run_synth()
            ok = bool(synth.get("通过")) and int(synth.get("锁存告警") or 0) == 0
            return {
                "编号": code,
                "标题": meta["标题"],
                "核对通过": ok,
                "说明": synth.get("说明") or meta["说明"],
                "期望": meta["期望"],
            }
        if self._last_sim is None or code == "C19":
            sim = self.run_sim()
        else:
            sim = self._last_sim or self.run_sim()
        ok = bool(sim.get("通过")) and int(sim.get("失败条数") or 1) == 0
        return {
            "编号": code,
            "标题": meta["标题"],
            "核对通过": ok,
            "说明": sim.get("日志摘要") or meta["说明"],
            "期望": meta["期望"],
        }

    def run_all_cases(self) -> dict[str, Any]:
        rows = []
        faults0 = self.stats.process_faults
        for c in CASES:
            if c["编号"] == "C20":
                rows.append(self.run_case("C20"))
            elif c["编号"] == "C19":
                rows.append(self.run_case("C19"))
            else:
                if self._last_sim is None:
                    self.run_sim()
                sim = self._last_sim or {}
                base_ok = bool(sim.get("通过"))
                rows.append(
                    {
                        "编号": c["编号"],
                        "标题": c["标题"],
                        "核对通过": base_ok,
                        "说明": sim.get("日志摘要") or c["说明"],
                        "期望": c["期望"],
                    }
                )
                self.stats.case_count += 1
        failed = sum(1 for r in rows if not r["核对通过"])
        return {
            "结果列表": rows,
            "未过条数": failed,
            "进程异常合计": self.stats.process_faults - faults0,
            "说明": "工况表批量核对完成",
        }
