#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
把 Markdown 报告发布到 GitHub Pages，返回公网链接（供微信只发短摘要+链接）。

用法:
    python publish_report.py <报告.md路径> [--slug 自定义文件名]

输出:
    成功时打印公网链接，例如:
    https://<owner>.github.io/<repo>/reports/%E6%94%BF%E7%AD%96%E6%97%A9%E6%8A%A5_20261208.html

配置（优先环境变量，便于换机器复用）:
    GITHUB_PAGES_OWNER    GitHub 用户名，默认 Bj2020wang
    GITHUB_PAGES_REPO     仓库名，默认 workbuddy-calendar
    GITHUB_PAGES_BRANCH   分支，默认 main
    GITHUB_PAGES_BASE     Pages 根 URL，默认 https://<owner>.github.io/<repo>

Token 读取顺序:
    1) 环境变量 GITHUB_TOKEN
    2) 同目录 .github_token 文件（仅存本机，务必加入 .gitignore）

注意:
    - 报告文件名含中文时必须 URL 编码，否则 GitHub API 404。
    - GitHub Pages 构建有约 1 分钟延迟，刚提交时 404 属正常。
    - 发布失败时不要让 agent 报错给用户，降级写「详细版：本地文件」。
"""
import sys
import os
import re
import json
import base64
import argparse
import urllib.request
import urllib.error
import urllib.parse

REPO_OWNER = os.environ.get("GITHUB_PAGES_OWNER", "Bj2020wang")
REPO_NAME = os.environ.get("GITHUB_PAGES_REPO", "workbuddy-calendar")
BRANCH = os.environ.get("GITHUB_PAGES_BRANCH", "main")
PAGES_BASE = os.environ.get(
    "GITHUB_PAGES_BASE", f"https://{REPO_OWNER}.github.io/{REPO_NAME}"
)


def get_token():
    t = os.environ.get("GITHUB_TOKEN", "").strip()
    if t:
        return t
    token_file = os.path.join(os.path.dirname(os.path.abspath(__file__)), ".github_token")
    if os.path.exists(token_file):
        with open(token_file, "r", encoding="utf-8") as f:
            return f.read().strip()
    return ""


def inline(s):
    s = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", s)
    s = re.sub(r"`(.+?)`", r"<code>\1</code>", s)
    s = re.sub(r"\[(.+?)\]\((https?://[^)]+)\)", r'<a href="\2" target="_blank">\1</a>', s)
    return s


def md_to_html(md_text, title):
    """极简 Markdown -> HTML，够报告用；不依赖第三方库。"""
    lines = md_text.split("\n")
    out = []
    in_table = False
    in_list = False
    for raw in lines:
        line = raw.rstrip()
        stripped = line.strip()
        if stripped.startswith("|") and stripped.endswith("|"):
            cells = [c.strip() for c in stripped.strip("|").split("|")]
            if all(re.fullmatch(r":?-{2,}:?", c) for c in cells):
                continue  # 分隔行
            if not in_table:
                out.append("<table>")
                in_table = True
                tag = "th"
            else:
                tag = "td"
            out.append("<tr>" + "".join(f"<{tag}>{c}</{tag}>" for c in cells) + "</tr>")
            continue
        elif in_table:
            out.append("</table>")
            in_table = False
        m = re.match(r"^(#{1,6})\s+(.*)$", stripped)
        if m:
            lvl = len(m.group(1))
            out.append(f"<h{lvl}>{inline(m.group(2))}</h{lvl}>")
            continue
        if re.fullmatch(r"-{3,}", stripped):
            out.append("<hr>")
            continue
        m = re.match(r"^[-*]\s+(.*)$", stripped)
        if m:
            if not in_list:
                out.append("<ul>")
                in_list = True
            out.append(f"<li>{inline(m.group(1))}</li>")
            continue
        elif in_list:
            out.append("</ul>")
            in_list = False
        if not stripped:
            continue
        out.append(f"<p>{inline(stripped)}</p>")
    if in_table:
        out.append("</table>")
    if in_list:
        out.append("</ul>")
    return HTML_TMPL.format(title=title, body="\n".join(out))


HTML_TMPL = """<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>{title}</title>
<style>
body{{font-family:-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;line-height:1.7;max-width:860px;margin:0 auto;padding:20px;color:#222}}
h1{{border-bottom:2px solid #c0392b;padding-bottom:8px}}
h2{{margin-top:28px;border-left:4px solid #c0392b;padding-left:10px}}
table{{border-collapse:collapse;width:100%;margin:14px 0;font-size:14px}}
th,td{{border:1px solid #ddd;padding:8px;text-align:left}}
th{{background:#f5f5f5}}
code{{background:#f4f4f4;padding:2px 5px;border-radius:3px}}
hr{{border:0;border-top:1px solid #eee;margin:24px 0}}
a{{color:#c0392b}}
</style></head><body>
{body}
</body></html>"""


def api(method, path, token, payload=None):
    # 路径中的中文文件名需 URL 编码；?ref=main 查询串保留
    base_path, sep, query = path.partition("?")
    safe_path = urllib.parse.quote(base_path, safe="/")
    if sep:
        safe_path += "?" + query
    url = f"https://api.github.com/repos/{REPO_OWNER}/{REPO_NAME}/{safe_path}"
    data = json.dumps(payload).encode("utf-8") if payload else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Authorization", f"Bearer {token}")
    req.add_header("Accept", "application/vnd.github+json")
    req.add_header("User-Agent", "workbuddy-report-publisher")
    if data:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", "ignore")
        raise RuntimeError(f"GitHub API {method} {path} failed: HTTP {e.code} {body[:300]}")


def get_file_sha(path, token):
    try:
        r = api("GET", f"contents/{path}?ref={BRANCH}", token)
        return r.get("sha")
    except RuntimeError:
        return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("md_path", help="Markdown 报告路径")
    ap.add_argument("--slug", help="输出文件名（不含扩展名），默认用报告文件名")
    args = ap.parse_args()

    token = get_token()
    if not token:
        print("ERROR: 未找到 GitHub token。请设置 GITHUB_TOKEN 或在本脚本目录放 .github_token。", file=sys.stderr)
        sys.exit(2)

    md_path = os.path.abspath(args.md_path)
    if not os.path.exists(md_path):
        print(f"ERROR: 文件不存在: {md_path}", file=sys.stderr)
        sys.exit(1)

    with open(md_path, "r", encoding="utf-8") as f:
        md_text = f.read()

    base = os.path.splitext(os.path.basename(md_path))[0]
    slug = args.slug or base
    html = md_to_html(md_text, base)

    remote_path = f"reports/{slug}.html"
    content_b64 = base64.b64encode(html.encode("utf-8")).decode("ascii")
    payload = {
        "message": f"Publish report: {slug}",
        "content": content_b64,
        "branch": BRANCH,
    }
    sha = get_file_sha(remote_path, token)
    if sha:
        payload["sha"] = sha  # 更新已有文件

    api("PUT", f"contents/{remote_path}", token, payload)
    link = f"{PAGES_BASE}/{urllib.parse.quote(remote_path, safe='/')}"
    print(link)


if __name__ == "__main__":
    main()
