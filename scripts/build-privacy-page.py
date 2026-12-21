#!/usr/bin/env python3
"""Render PRIVACY.md into site/privacy/index.html (the public privacy policy URL).

Standard library only. Handles the Markdown PRIVACY.md uses: headings, paragraphs,
bullet lists (two levels), tables, bold, italic, inline code and links.

Usage: python3 scripts/build-privacy-page.py
"""
import html
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCE = ROOT / "PRIVACY.md"
TARGET = ROOT / "site" / "privacy" / "index.html"
SITE = "https://stackconnect.016.one/"


def inline(text: str) -> str:
    out = html.escape(text, quote=False)
    out = re.sub(r"`([^`]+)`", r"<code>\1</code>", out)
    out = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", out)
    out = re.sub(r"(?<![\w*])_([^_]+)_(?![\w*])", r"<em>\1</em>", out)
    out = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", r'<a href="\2">\1</a>', out)
    return out


def render(markdown: str) -> tuple[str, str]:
    lines = markdown.splitlines()
    body: list[str] = []
    title = "Privacy Policy"
    i = 0
    paragraph: list[str] = []

    def flush_paragraph():
        if paragraph:
            body.append(f"<p>{inline(' '.join(paragraph))}</p>")
            paragraph.clear()

    while i < len(lines):
        line = lines[i]
        stripped = line.strip()
        if not stripped:
            flush_paragraph()
            i += 1
            continue
        heading = re.match(r"^(#{1,6})\s+(.*)$", stripped)
        if heading:
            flush_paragraph()
            level = len(heading.group(1))
            if level == 1:
                title = heading.group(2)
            body.append(f"<h{level}>{inline(heading.group(2))}</h{level}>")
            i += 1
            continue
        if stripped.startswith("|"):
            flush_paragraph()
            rows = []
            while i < len(lines) and lines[i].strip().startswith("|"):
                rows.append([c.strip() for c in lines[i].strip().strip("|").split("|")])
                i += 1
            head, rest = rows[0], [r for r in rows[1:] if not all(re.fullmatch(r":?-+:?", c) for c in r)]
            body.append('<div class="table"><table>')
            body.append("<thead><tr>" + "".join(f"<th>{inline(c)}</th>" for c in head) + "</tr></thead>")
            body.append("<tbody>")
            for row in rest:
                body.append("<tr>" + "".join(f"<td>{inline(c)}</td>" for c in row) + "</tr>")
            body.append("</tbody></table></div>")
            continue
        if re.match(r"^\s*- ", line):
            flush_paragraph()
            body.append("<ul>")
            open_sub = False
            open_item = False
            while i < len(lines) and re.match(r"^\s*- ", lines[i]):
                item = lines[i]
                indent = len(item) - len(item.lstrip())
                text = inline(item.strip()[2:])
                if indent >= 2:
                    if not open_sub:
                        body.append("<ul>")
                        open_sub = True
                    body.append(f"<li>{text}</li>")
                else:
                    if open_sub:
                        body.append("</ul>")
                        open_sub = False
                    if open_item:
                        body.append("</li>")
                    body.append(f"<li>{text}")
                    open_item = True
                i += 1
            if open_sub:
                body.append("</ul>")
            if open_item:
                body.append("</li>")
            body.append("</ul>")
            continue
        paragraph.append(stripped)
        i += 1
    flush_paragraph()
    # The page has its own <h1>; drop the duplicate from the Markdown.
    body = [b for b in body if not b.startswith("<h1>")]
    return title, "\n".join(body)


def main():
    title, content = render(SOURCE.read_text(encoding="utf-8"))
    page = f"""<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{html.escape(title)}</title>
  <meta name="description" content="How StackConnect handles your data: what stays on your device, what is sent to Apple and Google, Google user data, analytics and StackConnect Push.">
  <link rel="canonical" href="{SITE}privacy/">
  <meta name="robots" content="index, follow">
  <meta name="theme-color" content="#0a6cff">
  <link rel="icon" href="../assets/icon.png">
  <link rel="apple-touch-icon" href="../assets/icon.png">
  <link rel="stylesheet" href="../assets/site.css">
  <style>
    .policy {{ max-width: 760px; }}
    .policy h2 {{ font-size: 24px; margin: 36px 0 12px; }}
    .policy h3 {{ font-size: 19px; margin: 28px 0 8px; }}
    .policy p, .policy li {{ color: var(--text); }}
    .policy ul {{ padding-left: 22px; margin: 0 0 14px; }}
    .policy li {{ margin: 0 0 6px; }}
    .policy code {{ font-size: 0.9em; background: var(--surface); border: 1px solid var(--line); border-radius: 6px; padding: 0 4px; }}
    .policy .table {{ overflow-x: auto; margin: 0 0 16px; }}
    .policy table {{ border-collapse: collapse; font-size: 15px; width: 100%; }}
    .policy th, .policy td {{ border: 1px solid var(--line); padding: 8px 10px; text-align: left; vertical-align: top; }}
    .policy th {{ background: var(--surface); }}
  </style>
</head>
<body>
  <!-- Generated from PRIVACY.md by scripts/build-privacy-page.py. Edit PRIVACY.md, then run the script. -->
  <nav class="topnav"><a href="../">StackConnect</a></nav>
  <header class="wrap page">
    <p class="crumbs"><a href="../">StackConnect</a> › Privacy policy</p>
    <h1>{html.escape(title)}</h1>
  </header>
  <main class="wrap policy prose">
{content}
  </main>
  <footer class="wrap">
    <nav>
      <a href="../">Home</a>
      <a href="https://github.com/r1b2ns/stack-connect">GitHub</a>
      <a href="https://github.com/r1b2ns/stack-connect/issues">Support</a>
    </nav>
  </footer>
</body>
</html>
"""
    TARGET.parent.mkdir(parents=True, exist_ok=True)
    TARGET.write_text(page, encoding="utf-8")
    print(f"Wrote {TARGET.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
