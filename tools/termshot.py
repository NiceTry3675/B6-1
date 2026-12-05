#!/usr/bin/env python3
"""실제 명령 실행 결과(텍스트)를 터미널 모양 PNG로 렌더링한다.

사용법: python3 tools/termshot.py <입력.txt> <출력.png> "<창 제목>"
- 입력 텍스트는 실제로 실행한 명령과 출력 그대로여야 한다(편집 금지, GUID 마스킹만 허용).
- headless Chrome으로 렌더링한다.
"""
import html
import os
import subprocess
import sys
import tempfile
import unicodedata

CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"


def main() -> None:
    src, out, title = sys.argv[1], sys.argv[2], sys.argv[3]
    text = open(src, encoding="utf-8").read().rstrip("\n")
    lines = text.split("\n")
    body = []
    for ln in lines:
        esc = html.escape(ln) or "&nbsp;"
        if ln.startswith("$ ") or ln.startswith("azureuser@"):
            esc = f'<span class="cmd">{esc}</span>'
        elif ln.startswith("#"):
            esc = f'<span class="cmt">{esc}</span>'
        body.append(f"<div>{esc}</div>")
    width = 1200
    cols = 136  # (1200 - 좌우 패딩) / Menlo 14px 글자 폭 ≈ 8.43px
    def disp(ln: str) -> int:  # 한글 등 전각 문자는 2칸으로 계산
        return sum(2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in ln)
    rows = sum(max(1, -(-disp(ln) // cols)) for ln in lines)
    height = 34 + 16 + 21 * rows + 30
    page = f"""<!DOCTYPE html><html><head><meta charset="utf-8"><style>
html,body{{margin:0;background:#1e1f22;}}
.win{{width:{width}px;}}
.bar{{height:34px;background:#2d2f33;display:flex;align-items:center;padding:0 14px;gap:8px;
      font:13px -apple-system,"Apple SD Gothic Neo",sans-serif;color:#c9ccd1;}}
.dot{{width:12px;height:12px;border-radius:50%;display:inline-block}}
.t{{margin-left:12px}}
pre{{margin:0;padding:16px 18px 22px;font:14px/21px Menlo,"D2Coding","Apple SD Gothic Neo",monospace;
     color:#d7dae0;white-space:pre-wrap;word-break:break-all}}
.cmd{{color:#7ee787;font-weight:bold}} .cmt{{color:#8b949e}}
</style></head><body><div class="win">
<div class="bar"><span class="dot" style="background:#ff5f57"></span><span class="dot" style="background:#febc2e"></span>
<span class="dot" style="background:#28c840"></span><span class="t">{html.escape(title)}</span></div>
<pre>{''.join(body)}</pre></div></body></html>"""
    with tempfile.NamedTemporaryFile("w", suffix=".html", delete=False, encoding="utf-8") as f:
        f.write(page)
        tmp = f.name
    try:
        subprocess.run(
            [CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars",
             "--force-device-scale-factor=2", f"--window-size={width},{height}",
             f"--screenshot={os.path.abspath(out)}", f"file://{tmp}"],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
    finally:
        os.unlink(tmp)
    print(out)


if __name__ == "__main__":
    main()
