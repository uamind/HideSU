#!/usr/bin/env python3
"""生成仓库的 star 趋势图（自绘 SVG，零第三方依赖）。

为什么自己画：star-history.com 这类服务的 API 经常对仓库/令牌限流（本项目早期实测直接 403），
README 里挂一张时好时坏的图不如自己出一张稳定的。

数据来源：GitHub REST /repos/{owner}/{repo}/stargazers，带
`Accept: application/vnd.github.star+json` 拿每条 star 的时间戳，按天累计。
输出：亮色/暗色两张 SVG，供 README 用 <picture> 按系统主题切换。

用法：
    GITHUB_TOKEN=xxx python3 tools/star-history/gen_svg.py uamind/HideSU assets
不带 token 也能跑（公开仓库，未认证限流 60 次/小时），CI 里传 GITHUB_TOKEN。
"""

from __future__ import annotations

import json
import os
import sys
import urllib.error
import urllib.request
from datetime import date, datetime, timedelta
from pathlib import Path

API = "https://api.github.com/repos/{repo}/stargazers"


def fetch_stars(repo: str) -> list[date]:
    """返回按时间升序的 star 日期列表。"""
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    dates: list[date] = []
    page = 1
    while True:
        url = f"{API.format(repo=repo)}?per_page=100&page={page}"
        req = urllib.request.Request(url)
        req.add_header("Accept", "application/vnd.github.star+json")
        req.add_header("X-GitHub-Api-Version", "2022-11-28")
        req.add_header("User-Agent", "hidesu-star-history")
        if token:
            req.add_header("Authorization", f"Bearer {token}")
        try:
            with urllib.request.urlopen(req, timeout=30) as resp:
                batch = json.load(resp)
                link = resp.headers.get("Link", "")
        except urllib.error.HTTPError as exc:
            raise SystemExit(f"GitHub API 请求失败：{exc.code} {exc.reason}（{url}）") from exc
        for item in batch:
            stamp = item.get("starred_at") if isinstance(item, dict) else None
            dates.append(_as_date(stamp))
        if 'rel="next"' not in link or not batch:
            break
        page += 1
    dates.sort()
    return dates


def _as_date(stamp: str | None) -> date:
    if not stamp:
        return date.today()
    return datetime.fromisoformat(stamp.replace("Z", "+00:00")).date()


def _nice_step(raw: float) -> int:
    """把刻度步长收成 1/2/2.5/3/4/5×10^k 的整数，避免 y 轴出现 19、38 这类怪值。

    10 的整数次幂那一档只给 1/2/5，否则会出现 2.5/7.5 这种小数刻度。
    """
    exp = 0
    while True:
        mults = (1, 2, 5) if exp == 0 else (1, 2, 2.5, 3, 4, 5)
        for mult in mults:
            cand = mult * (10 ** exp)
            if cand >= raw:
                return int(cand)
        exp += 1


def cumulative(points: list[date]) -> list[tuple[date, int]]:
    """按天累计成阶梯序列。"""
    if not points:
        return []
    counts: dict[date, int] = {}
    for d in points:
        counts[d] = counts.get(d, 0) + 1
    out: list[tuple[date, int]] = []
    running = 0
    for d in sorted(counts):
        running += counts[d]
        out.append((d, running))
    return out


THEMES = {
    "light": {
        "bg": "#ffffff",
        "grid": "#d8dee4",
        "axis": "#8c959f",
        "line": "#0969da",
        "fill": "#0969da",
        "text": "#57606a",
        "title": "#1f2328",
    },
    "dark": {
        "bg": "#0d1117",
        "grid": "#30363d",
        "axis": "#6e7681",
        "line": "#58a6ff",
        "fill": "#58a6ff",
        "text": "#8b949e",
        "title": "#e6edf3",
    },
}

W, H = 760, 320
PAD_L, PAD_R, PAD_T, PAD_B = 58, 26, 40, 46


def render(steps: list[tuple[date, int]], total: int, theme_name: str) -> str:
    c = THEMES[theme_name]
    plot_w = W - PAD_L - PAD_R
    plot_h = H - PAD_T - PAD_B

    today = date.today()
    if steps:
        start = steps[0][0]
    else:
        start = today - timedelta(days=30)
    if start >= today:
        start = today - timedelta(days=1)
    span_days = max((today - start).days, 1)
    # 顶部留 10% 余量，再把刻度步长收成 1/2/5×10^k，保证标签是整数
    if total:
        ticks = 4
        step = _nice_step(max(total * 1.1 / 4, 1))
        y_max = step * ticks
    else:
        ticks = 1
        y_max = 1

    def sx(d: date) -> float:
        return PAD_L + (d - start).days / span_days * plot_w

    def sy(v: float) -> float:
        return PAD_T + plot_h - (v / y_max) * plot_h

    parts: list[str] = []
    parts.append(
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" '
        f'viewBox="0 0 {W} {H}" role="img" aria-label="Star history">'
    )
    parts.append(f"<style>text{{font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif}}</style>")
    parts.append(f'<rect width="{W}" height="{H}" fill="{c["bg"]}" rx="10"/>')

    # 标题
    parts.append(
        f'<text x="{PAD_L}" y="24" font-size="14" font-weight="600" fill="{c["title"]}">'
        f"Star history · {total} star{'s' if total != 1 else ''}</text>"
    )

    # 横向网格 + y 轴刻度
    for i in range(ticks + 1):
        v = y_max * i / ticks
        y = sy(v)
        parts.append(
            f'<line x1="{PAD_L}" y1="{y:.1f}" x2="{W - PAD_R}" y2="{y:.1f}" '
            f'stroke="{c["grid"]}" stroke-width="1" stroke-dasharray="{0 if i == 0 else 3}"/>'
        )
        parts.append(
            f'<text x="{PAD_L - 10}" y="{y + 4:.1f}" font-size="11" fill="{c["text"]}" '
            f'text-anchor="end">{int(round(v))}</text>'
        )

    # x 轴日期刻度（首/中/末）
    for frac in (0.0, 0.5, 1.0):
        d = start + timedelta(days=round(span_days * frac))
        x = sx(d)
        anchor = "start" if frac == 0 else ("end" if frac == 1 else "middle")
        parts.append(
            f'<text x="{x:.1f}" y="{H - PAD_B + 20}" font-size="11" fill="{c["text"]}" '
            f'text-anchor="{anchor}">{d.isoformat()}</text>'
        )

    if steps:
        pts = [(sx(d), sy(v)) for d, v in steps]
        # 阶梯线：先横后竖
        path: list[str] = [f"M {PAD_L:.1f} {sy(0):.1f}"]
        prev_y = sy(0)
        for x, y in pts:
            path.append(f"H {x:.1f}")
            path.append(f"V {y:.1f}")
        last_x = pts[-1][0]
        # 面积
        area = " ".join(path) + f" H {last_x:.1f} V {sy(0):.1f} Z"
        parts.append(f'<path d="{area}" fill="{c["fill"]}" fill-opacity="0.14"/>')
        parts.append(
            f'<path d="{" ".join(path)}" fill="none" stroke="{c["line"]}" stroke-width="2.2" '
            f'stroke-linejoin="round" stroke-linecap="round"/>'
        )
        parts.append(f'<circle cx="{last_x:.1f}" cy="{pts[-1][1]:.1f}" r="3.5" fill="{c["line"]}"/>')
    else:
        parts.append(
            f'<line x1="{PAD_L}" y1="{sy(0):.1f}" x2="{W - PAD_R}" y2="{sy(0):.1f}" '
            f'stroke="{c["line"]}" stroke-width="2.2"/>'
        )
        parts.append(
            f'<text x="{(PAD_L + W - PAD_R) / 2:.1f}" y="{sy(0) - 12:.1f}" font-size="12" '
            f'fill="{c["text"]}" text-anchor="middle">No stars yet — this chart grows on its own</text>'
        )

    parts.append("</svg>")
    return "\n".join(parts) + "\n"


def main() -> int:
    repo = sys.argv[1] if len(sys.argv) > 1 else "uamind/HideSU"
    outdir = Path(sys.argv[2] if len(sys.argv) > 2 else "assets")
    outdir.mkdir(parents=True, exist_ok=True)

    stars = fetch_stars(repo)
    steps = cumulative(stars)
    total = len(stars)
    for theme in ("light", "dark"):
        path = outdir / f"star-history-{theme}.svg"
        path.write_text(render(steps, total, theme), encoding="utf-8")
        print(f"wrote {path} ({path.stat().st_size} B)")
    print(f"{repo}: {total} star(s), {len(steps)} active day(s)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
