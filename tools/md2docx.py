#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""md2docx —— 把仓库里的 Markdown 计划书排成正式 Word 文档。
用法: python3 tools/md2docx.py in.md out.docx --title T --subtitle S --meta k=v ...
"""
import re
import sys
from docx import Document
from docx.enum.section import WD_SECTION
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH, WD_BREAK
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Cm, Pt, RGBColor

ACCENT = RGBColor(0x0E, 0x8F, 0x72)
INK = RGBColor(0x11, 0x1A, 0x24)
MUTED = RGBColor(0x5B, 0x6B, 0x7C)
FONT_CN = "微软雅黑"
FONT_MONO = "Consolas"


def set_cn_font(run, name=FONT_CN):
    run.font.name = name
    rpr = run._element.get_or_add_rPr()
    rfonts = rpr.find(qn("w:rFonts"))
    if rfonts is None:
        rfonts = OxmlElement("w:rFonts")
        rpr.append(rfonts)
    rfonts.set(qn("w:eastAsia"), name)
    rfonts.set(qn("w:ascii"), name)
    rfonts.set(qn("w:hAnsi"), name)


def shade(cell, hex_fill):
    tcPr = cell._tc.get_or_add_tcPr()
    shd = OxmlElement("w:shd")
    shd.set(qn("w:val"), "clear")
    shd.set(qn("w:color"), "auto")
    shd.set(qn("w:fill"), hex_fill)
    tcPr.append(shd)


def col_widths(rows, usable_cm, ncol):
    import unicodedata

    def w(s):
        n = 0
        for ch in s:
            n += 2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1
        return n

    lens = [0] * ncol
    for row in rows[:10]:
        for i, txt in enumerate(row[:ncol]):
            lens[i] = max(lens[i], min(w(txt), 30))
    total = sum(lens) or 1
    raw = [max(1.5, min(6.2, usable_cm * l / total)) for l in lens]
    s = sum(raw)
    return [x * usable_cm / s for x in raw]


def mark_header(row):
    trPr = row._tr.get_or_add_trPr()
    el = OxmlElement("w:tblHeader")
    el.set(qn("w:val"), "true")
    trPr.append(el)


def no_split(row):
    trPr = row._tr.get_or_add_trPr()
    el = OxmlElement("w:cantSplit")
    el.set(qn("w:val"), "true")
    trPr.append(el)


def add_field(paragraph, instr):
    run = paragraph.add_run()
    fld = OxmlElement("w:fldChar")
    fld.set(qn("w:fldCharType"), "begin")
    instr_el = OxmlElement("w:instrText")
    instr_el.set(qn("xml:space"), "preserve")
    instr_el.text = instr
    end = OxmlElement("w:fldChar")
    end.set(qn("w:fldCharType"), "end")
    run._r.append(fld)
    run._r.append(instr_el)
    run._r.append(end)


def inline(paragraph, text, size=10.5, color=INK, bold=False):
    """解析 **粗体** 与 `代码`，逐段写入 run。"""
    text = text.replace("\\|", "|")
    tokens = re.split(r"(\*\*[^*]+\*\*|`[^`]+`)", text)
    for tok in tokens:
        if not tok:
            continue
        if tok.startswith("**") and tok.endswith("**") and len(tok) > 4:
            r = paragraph.add_run(tok[2:-2])
            r.bold = True
            set_cn_font(r)
        elif tok.startswith("`") and tok.endswith("`") and len(tok) > 2:
            r = paragraph.add_run(tok[1:-1])
            r.font.name = FONT_MONO
            set_cn_font(r, FONT_MONO)
            r.font.color.rgb = ACCENT
        else:
            r = paragraph.add_run(tok)
            set_cn_font(r)
            r.bold = bold
        r.font.size = Pt(size)
        if not (tok.startswith("`") and tok.endswith("`")):
            r.font.color.rgb = color


def build(md_path, out_path, title, subtitle, meta):
    doc = Document()

    # 页面
    sec = doc.sections[0]
    sec.page_width, sec.page_height = Cm(21.0), Cm(29.7)
    sec.left_margin = sec.right_margin = Cm(2.2)
    sec.top_margin = Cm(2.4)
    sec.bottom_margin = Cm(2.0)
    usable = Cm(21.0 - 4.4)

    # 正文样式
    normal = doc.styles["Normal"]
    normal.font.name = FONT_CN
    normal.font.size = Pt(10.5)
    normal.font.color.rgb = INK
    normal.element.rPr.rFonts.set(qn("w:eastAsia"), FONT_CN)

    for name, size, color, before, after in [
        ("Heading 1", 14, ACCENT, 16, 6),
        ("Heading 2", 12, INK, 12, 4),
        ("Heading 3", 10.5, MUTED, 10, 3),
    ]:
        st = doc.styles[name]
        st.font.name = FONT_CN
        st.font.size = Pt(size)
        st.font.bold = True
        st.font.color.rgb = color
        st.paragraph_format.space_before = Pt(before)
        st.paragraph_format.space_after = Pt(after)
        st.element.rPr.rFonts.set(qn("w:eastAsia"), FONT_CN)

    # ---------- 封面 ----------
    for _ in range(3):
        doc.add_paragraph()
    p = doc.add_paragraph()
    p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    r = p.add_run(title)
    set_cn_font(r)
    r.font.size = Pt(30)
    r.bold = True
    r.font.color.rgb = INK

    p = doc.add_paragraph()
    p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    r = p.add_run(subtitle)
    set_cn_font(r)
    r.font.size = Pt(15)
    r.font.color.rgb = ACCENT

    p = doc.add_paragraph()
    p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    r = p.add_run("————————————————————")
    r.font.color.rgb = ACCENT
    r.font.size = Pt(11)

    doc.add_paragraph()
    if meta:
        t = doc.add_table(rows=0, cols=2)
        t.alignment = WD_TABLE_ALIGNMENT.CENTER
        t.style = "Table Grid"
        for k, v in meta:
            row = t.add_row().cells
            row[0].width = Cm(4.2)
            row[1].width = Cm(8.0)
            shade(row[0], "EAF6F2")
            pa = row[0].paragraphs[0]
            inline(pa, k, 10, MUTED, True)
            pb = row[1].paragraphs[0]
            inline(pb, v, 10)

    doc.add_paragraph().add_run().add_break(WD_BREAK.PAGE)

    # ---------- 正文 ----------
    lines = open(md_path, encoding="utf-8").read().splitlines()
    i, first_h1, bullets = 0, True, 0
    while i < len(lines):
        line = lines[i]
        s = line.strip()

        if s.startswith("```"):
            i += 1
            block = []
            while i < len(lines) and not lines[i].strip().startswith("```"):
                block.append(lines[i])
                i += 1
            i += 1
            for code in block:
                p = doc.add_paragraph()
                p.paragraph_format.left_indent = Cm(0.4)
                p.paragraph_format.space_after = Pt(0)
                p.paragraph_format.line_spacing = 1.0
                r = p.add_run(code if code else " ")
                r.font.name = FONT_MONO
                set_cn_font(r, FONT_MONO)
                r.font.size = Pt(8.5)
                r.font.color.rgb = RGBColor(0x1F, 0x3A, 0x33)
                pPr = p._p.get_or_add_pPr()
                shd = OxmlElement("w:shd")
                shd.set(qn("w:val"), "clear")
                shd.set(qn("w:fill"), "F4F7F6")
                pPr.append(shd)
            doc.add_paragraph().paragraph_format.space_after = Pt(2)
            continue

        if s.startswith("|"):
            rows = []
            while i < len(lines) and lines[i].strip().startswith("|"):
                row = [c.strip() for c in lines[i].strip().strip("|").split("|")]
                if not re.match(r"^[:\-\s]+$", "".join(row)):
                    rows.append(row)
                i += 1
            if not rows:
                continue
            ncol = max(len(r) for r in rows)
            table = doc.add_table(rows=0, cols=ncol)
            table.style = "Table Grid"
            table.autofit = False
            widths = col_widths(rows, 16.6, ncol)
            for ri, row in enumerate(rows):
                cells = table.add_row().cells
                if ri == 0:
                    mark_header(table.rows[0])
                no_split(table.rows[ri])
                for ci in range(ncol):
                    text = row[ci] if ci < len(row) else ""
                    cell = cells[ci]
                    cell.width = Cm(widths[ci])
                    para = cell.paragraphs[0]
                    para.paragraph_format.space_before = Pt(1)
                    para.paragraph_format.space_after = Pt(1)
                    if ri == 0:
                        shade(cell, "0E8F72")
                        inline(para, text, 9, RGBColor(0xFF, 0xFF, 0xFF), True)
                    else:
                        if ri % 2 == 0:
                            shade(cell, "F6FAF8")
                        inline(para, text, 9)
            doc.add_paragraph().paragraph_format.space_after = Pt(2)
            continue

        if s.startswith("#"):
            level = len(s) - len(s.lstrip("#"))
            text = s[level:].strip()
            if level == 1 and first_h1:
                first_h1 = False
                i += 1
                continue
            h = doc.add_heading(level=min(level, 3))
            inline(h, text, {1: 14, 2: 12, 3: 10.5}.get(level, 10.5),
                   ACCENT if level == 1 else (INK if level == 2 else MUTED), True)
            i += 1
            continue

        if s.startswith("> "):
            p = doc.add_paragraph()
            p.paragraph_format.left_indent = Cm(0.5)
            pPr = p._p.get_or_add_pPr()
            shd = OxmlElement("w:shd")
            shd.set(qn("w:val"), "clear")
            shd.set(qn("w:fill"), "F2F7F5")
            pPr.append(shd)
            inline(p, s[2:], 9.5, MUTED)
            i += 1
            continue

        if s.startswith("- "):
            p = doc.add_paragraph(style="List Bullet")
            p.paragraph_format.space_after = Pt(2)
            inline(p, s[2:], 10)
            i += 1
            continue

        m = re.match(r"^(\d+)\.\s+(.*)$", s)
        if m:
            p = doc.add_paragraph()
            p.paragraph_format.left_indent = Cm(0.6)
            p.paragraph_format.space_after = Pt(2)
            inline(p, m.group(1) + ". " + m.group(2), 10)
            i += 1
            continue

        if s in ("---", "***", "___") or not s:
            i += 1
            continue

        p = doc.add_paragraph()
        p.paragraph_format.space_after = Pt(4)
        p.paragraph_format.line_spacing = 1.45
        inline(p, s, 10.5)
        i += 1

    # 页脚页码
    footer = sec.footer
    fp = footer.paragraphs[0]
    fp.alignment = WD_ALIGN_PARAGRAPH.CENTER
    r = fp.add_run(f"{title}   |   ")
    set_cn_font(r)
    r.font.size = Pt(8)
    r.font.color.rgb = MUTED
    add_field(fp, "PAGE")

    doc.save(out_path)
    return out_path


if __name__ == "__main__":
    args = sys.argv[1:]
    md, out = args[0], args[1]
    title, subtitle, meta = "", "", []
    k = 2
    while k < len(args):
        if args[k] == "--title":
            title = args[k + 1]; k += 2
        elif args[k] == "--subtitle":
            subtitle = args[k + 1]; k += 2
        elif args[k] == "--meta":
            key, _, val = args[k + 1].partition("=")
            meta.append((key, val)); k += 2
        else:
            k += 1
    build(md, out, title or "项目计划书", subtitle, meta)
    print("saved", out)
