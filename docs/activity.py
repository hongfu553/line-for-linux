#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
"""產生 README 的「專案活動」圖表：docs/activity.svg、activity.zh-TW.svg、activity.ja.svg。

提交紀錄來自 git；issue 和 PR 來自 GitHub API，需要環境變數 GITHUB_REPOSITORY 與 GITHUB_TOKEN
（.github/workflows/activity.yml 會提供）。沒有這兩個變數時沿用上一次的數字（docs/activity.json），沒有就是 0。
統計範圍是最近 30 天（UTC），並和再之前的 30 天比較。機器人的提交不計算。
"""
import collections
import datetime as dt
import json
import os
import re
import subprocess
import urllib.request
from xml.sax.saxutils import escape

DAYS = 30
HERE = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(HERE, "activity.json")
TODAY = dt.datetime.now(dt.timezone.utc).date()
TEXT = {
    "": dict(contrib="{} Commits in the Last 30 Days", issues="Issues", prs="Pull Requests", commits="Commits",
             n_issues="{} Issues Opened", n_prs="{} Pull Requests Opened", n_commits="{} Commits",
             opened="Opened", closed="Closed", past="past month", top="Top Contributors"),
    ".zh-TW": dict(contrib="最近 30 天有 {} 次提交", issues="Issues", prs="Pull Requests", commits="提交",
                   n_issues="新增 {} 個 Issue", n_prs="新增 {} 個 PR", n_commits="{} 次提交",
                   opened="新增", closed="關閉", past="與上月相比", top="主要貢獻者"),
    ".ja": dict(contrib="過去 30 日間のコミット：{} 件", issues="Issue", prs="プルリクエスト", commits="コミット",
                n_issues="新規 Issue：{} 件", n_prs="新規 PR：{} 件", n_commits="コミット：{} 件",
                opened="新規", closed="クローズ", past="前月比", top="主な貢献者"),
}


def git_commits():
    """[(日期, 作者)]；作者優先用 GitHub 帳號名稱。"""
    since = (TODAY - dt.timedelta(days=2 * DAYS + 1)).isoformat()
    out = subprocess.run(["git", "-C", HERE, "log", f"--since={since}", "--no-merges", "--format=%at%x09%ae%x09%an"],
                         check=True, capture_output=True, text=True).stdout
    result = []
    for line in out.splitlines():
        when, email, name = line.split("\t", 2)
        if "[bot]" in email or "[bot]" in name:
            continue
        login = re.fullmatch(r"(?:\d+\+)?([^@]+)@users\.noreply\.github\.com", email)
        result.append((dt.datetime.fromtimestamp(int(when), dt.timezone.utc).date(), login[1] if login else name))
    return result


def github_items():
    """[(是不是 PR, 開啟日期, 關閉日期或 None)]"""
    repo, token = os.environ.get("GITHUB_REPOSITORY"), os.environ.get("GITHUB_TOKEN")
    if not (repo and token):
        try:
            with open(CACHE, encoding="utf-8") as fp:
                items = json.load(fp)
        except FileNotFoundError:
            items = []
    else:
        since = (TODAY - dt.timedelta(days=2 * DAYS)).isoformat() + "T00:00:00Z"
        items, page = [], 1
        while True:
            request = urllib.request.Request(
                f"https://api.github.com/repos/{repo}/issues?state=all&since={since}&per_page=100&page={page}",
                headers={"Authorization": f"Bearer {token}", "Accept": "application/vnd.github+json"})
            with urllib.request.urlopen(request, timeout=30) as reply:
                batch = json.load(reply)
            items += [["pull_request" in i, i["created_at"][:10], (i["closed_at"] or "")[:10]] for i in batch]
            if len(batch) < 100:
                break
            page += 1
        with open(CACHE, "w", encoding="utf-8") as fp:
            json.dump(items, fp)
            fp.write("\n")
    day = dt.date.fromisoformat
    return [(pr, day(opened), day(closed) if closed else None) for pr, opened, closed in items]


def daily(dates):
    """回傳（最近 30 天每天的數量, 再之前 30 天的總數）"""
    count = collections.Counter((TODAY - d).days for d in dates if d)
    return [count[n] for n in range(DAYS - 1, -1, -1)], sum(count[n] for n in range(DAYS, 2 * DAYS))


def text(x, y, s, color, size=14, extra=""):
    return f'<text x="{x}" y="{y}" fill="{color}" font-size="{size}" {extra}>{escape(str(s))}</text>'


def card(x, y, w, h):
    return f'<rect x="{x + .5}" y="{y + .5}" width="{w - 1}" height="{h - 1}" rx="6" fill="none" stroke="#8b949e" stroke-opacity=".55"/>'


def heat(x, y, size, gap, values, color):
    top = max(values) or 1
    return "".join(f'<rect x="{x + i * (size + gap)}" y="{y}" width="{size}" height="{size}" rx="1.5" fill="{color}" '
                   f'fill-opacity="{.18 if not v else round(.45 + .55 * v / top, 2)}"/>' for i, v in enumerate(values))


def stat(x, title, now, before, color, t):
    diff = now - before
    up = diff >= 0
    percent = f" ({diff / before * 100:+.0f}%)" if before else ""
    shade = "#8b949e" if not diff else "#2da44e" if up else "#e5534b"
    arrow = "M0 8V0M-3.5 3.5L0 0L3.5 3.5" if up else "M0 0V8M-3.5 4.5L0 8L3.5 4.5"
    right = f'<g transform="translate({x + 254} 109)">' + text(0, 0, t["past"], shade, 12, 'text-anchor="end"') + "</g>"
    return (card(x, 58, 265, 71) + text(x + 10, 82, title, color) + text(x + 10, 109, f"{diff:+d}{percent}", "#8b949e", 12)
            + right
            + ('' if not diff else f'<path d="{arrow}" transform="translate({x + 170} 101)" stroke="{shade}" stroke-width="1.5" fill="none"/>'))


def bars(x, title, icon, color, series):
    """series：[(圖例, 每天的數量, 顏色)]，同一天的多個數列並排。"""
    out = [card(x, 138, 265, 121), f'<g transform="translate({x + 10} 158)" stroke="{color}" stroke-width="1.5" fill="none">{icon}</g>',
           text(x + 34, 171, title, color)]
    top = max([1] + [v for _, values, _ in series for v in values])
    step = 245 / DAYS
    width = (step - 1) / len(series)
    for n, (label, values, shade) in enumerate(series):
        if label:
            out.append(f'<circle cx="{x + 195}" cy="{158 + 15 * n}" r="5" fill="{shade}"/>' + text(x + 205, 162 + 15 * n, label, shade, 11))
        for i, v in enumerate(values):
            if v:
                h = round(52 * v / top, 1)
                out.append(f'<rect x="{x + 10 + i * step + n * width:.1f}" y="{258 - h}" width="{width:.1f}" height="{h}" fill="{shade}"/>')
    return "".join(out)


ICON_ISSUE = '<circle cx="8" cy="8" r="7"/><circle cx="8" cy="8" r="1"/>'
ICON_PR = '<circle cx="3" cy="3" r="2"/><circle cx="3" cy="13" r="2"/><circle cx="13" cy="13" r="2"/><path d="M3 5v6M13 11V6q0-3-3-3H8M10 1L8 3L10 5"/>'
ICON_COMMIT = '<circle cx="8" cy="8" r="3.5"/><path d="M0 8h4.5M11.5 8H16"/>'
ICON_GRID = '<path d="M0 1h20M0 6h5M7.5 6h5M15 6h5M0 11h5M7.5 11h5M15 11h5M0 16h5M7.5 16h5M15 16h5" stroke-width="3"/>'
ICON_HEART = '<path d="M8 14.5C-3 7 2-1 8 3.5C14-1 19 7 8 14.5z"/>'


def render(t, commits, items):
    c_days, c_before = daily(d for d, _ in commits)
    issues, issues_before = daily(o for pr, o, _ in items if not pr)
    issues_closed, _ = daily(c for pr, _, c in items if not pr)
    prs, prs_before = daily(o for pr, o, _ in items if pr)
    prs_closed, _ = daily(c for pr, _, c in items if pr)
    pink, blue, purple, orange, green = "#db4a94", "#4493f8", "#a371f7", "#f0752f", "#2da44e"
    out = [card(0, 0, 814, 48), f'<g transform="translate(10 15)" stroke="{pink}" fill="none">{ICON_GRID}</g>',
           text(40, 29, t["contrib"].format(sum(c_days)), pink), heat(535, 20, 8, 1, c_days, pink),
           stat(0, t["n_issues"].format(sum(issues)), sum(issues), issues_before, blue, t),
           stat(274.5, t["n_prs"].format(sum(prs)), sum(prs), prs_before, purple, t),
           stat(549, t["n_commits"].format(sum(c_days)), sum(c_days), c_before, orange, t),
           bars(0, t["issues"], ICON_ISSUE, blue, [(t["opened"], issues, blue), (t["closed"], issues_closed, "#2f5fa8")]),
           bars(274.5, t["prs"], ICON_PR, purple, [(t["opened"], prs, "#c46bf5"), (t["closed"], prs_closed, "#7a4fc9")]),
           bars(549, t["commits"], ICON_COMMIT, orange, [("", c_days, orange)]),
           card(0, 269, 814, 48), f'<g transform="translate(10 285)" stroke="{green}" stroke-width="1.8" fill="none">{ICON_HEART}</g>',
           text(36, 298, t["top"], green)]
    recent = collections.Counter(who for d, who in commits if (TODAY - d).days < DAYS)
    for n, (who, _) in enumerate(recent.most_common(4)):
        x = 190 + 150 * n
        values, _ = daily(d for d, w in commits if w == who)
        out.append(text(x, 288, who if len(who) <= 16 else who[:15] + "…", green, 12))
        out.append(heat(x, 296, 5, 1, values[:15], green) + heat(x, 303, 5, 1, values[15:], green))
    label = escape(t["contrib"].format(sum(c_days)), {'"': "&quot;"})
    font = "-apple-system,'Segoe UI','Noto Sans','Noto Sans CJK TC',Helvetica,Arial,sans-serif"
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="814" height="317" viewBox="0 0 814 317" role="img" '
            f'aria-label="{label}" font-family="{font}">' + "\n".join(out) + "</svg>\n")


def main():
    commits, items = git_commits(), github_items()
    for suffix, t in TEXT.items():
        with open(os.path.join(HERE, f"activity{suffix}.svg"), "w", encoding="utf-8") as fp:
            fp.write(render(t, commits, items))


if __name__ == "__main__":
    main()
