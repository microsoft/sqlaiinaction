#!/usr/bin/env python3
"""
Generate light + dark mode PowerPoint slides for Demo 3 —
Legacy CTE Post-filtering vs WITH APPROXIMATE comparison.
Shows 0/5 vs 5/5 hero impact plus side-by-side result tables.
"""

from pptx import Presentation
from pptx.util import Inches, Pt, Emu
from pptx.dml.color import RGBColor
from pptx.enum.text import PP_ALIGN, MSO_ANCHOR
import os

SLIDE_W = Inches(13.333)
SLIDE_H = Inches(7.5)
FONT = "Segoe UI"
MONO = "Cascadia Code"

# ─── Data from 06-legacy-vs-approximate.json ──────────────────────────────────

SEARCH_PROMPT = '"utterly tapped out and drowning in red ink"'
FILTER_CLAUSE = "WHERE LoanType = SmallBusiness AND CreditScore >= 700"

LEGACY_ROWS = [
    (65,  "SmallBusiness", 610, "Denied",  "0.6333", False),
    (104, "SmallBusiness", 660, "Default", "0.6444", False),
    (86,  "Auto",          605, "Denied",  "0.6805", False),
    (18,  "SmallBusiness", 690, "Default", "0.6822", False),
    (73,  "SmallBusiness", 625, "Denied",  "0.6863", False),
]

APPROX_ROWS = [
    (69,  "SmallBusiness", 775, "Active",     "0.7622", True),
    (105, "SmallBusiness", 790, "Active",     "0.7674", True),
    (17,  "SmallBusiness", 720, "Active",     "0.7757", True),
    (76,  "SmallBusiness", 785, "Active",     "0.7839", True),
    (16,  "SmallBusiness", 750, "PaidInFull", "0.7863", True),
]

CALLOUT = (
    "Legacy fetches the 5 nearest vectors ignoring filters, then throws away "
    "non-matching rows.  WITH APPROXIMATE keeps traversing the DiskANN graph "
    "until it finds 5 rows that satisfy ALL predicates."
)

TABLE_HEADERS = ["LoanId", "Type", "Score", "Outcome", "Distance", "Result"]
COL_WIDTHS_IN = [0.65, 1.25, 0.65, 0.95, 0.85, 1.15]  # total 5.50


# ─── Color Themes ─────────────────────────────────────────────────────────────

class LightTheme:
    bg           = RGBColor(0xFF, 0xFF, 0xFF)
    title_color  = RGBColor(0x00, 0x78, 0xD4)
    subtitle     = RGBColor(0x66, 0x66, 0x66)
    accent_line  = RGBColor(0x00, 0x78, 0xD4)
    prompt_bg    = RGBColor(0xF0, 0xF0, 0xF8)
    prompt_text  = RGBColor(0xA0, 0x50, 0x20)
    prompt_bdr   = RGBColor(0x00, 0x78, 0xD4)
    filter_text  = RGBColor(0x80, 0x80, 0x20)
    filter_bg    = RGBColor(0xF8, 0xF8, 0xEC)
    filter_bdr   = RGBColor(0xA0, 0xA0, 0x30)
    hero_red     = RGBColor(0xD1, 0x3A, 0x3A)
    hero_green   = RGBColor(0x10, 0x7C, 0x10)
    hero_label   = RGBColor(0x44, 0x44, 0x44)
    hero_vs      = RGBColor(0x88, 0x88, 0x88)
    tbl_header   = RGBColor(0x26, 0x4F, 0x78)
    tbl_hdr_text = RGBColor(0xFF, 0xFF, 0xFF)
    tbl_text     = RGBColor(0x33, 0x33, 0x33)
    tbl_border   = RGBColor(0xC0, 0xC0, 0xC0)
    tbl_alt_bg   = RGBColor(0xF5, 0xF5, 0xFA)
    pass_color   = RGBColor(0x10, 0x7C, 0x10)
    fail_color   = RGBColor(0xD1, 0x3A, 0x3A)
    dist_color   = RGBColor(0x00, 0x5A, 0x9E)
    callout_bg   = RGBColor(0xDE, 0xEC, 0xF9)
    callout_bdr  = RGBColor(0x00, 0x78, 0xD4)
    callout_text = RGBColor(0x33, 0x33, 0x33)
    legacy_hdr   = RGBColor(0xD1, 0x3A, 0x3A)
    approx_hdr   = RGBColor(0x10, 0x7C, 0x10)
    suffix       = ""


class DarkTheme:
    bg           = RGBColor(0x00, 0x00, 0x00)
    title_color  = RGBColor(0x4C, 0xAF, 0xF0)
    subtitle     = RGBColor(0xA0, 0xA0, 0xB8)
    accent_line  = RGBColor(0x4C, 0xAF, 0xF0)
    prompt_bg    = RGBColor(0x18, 0x18, 0x22)
    prompt_text  = RGBColor(0xCE, 0x91, 0x78)
    prompt_bdr   = RGBColor(0x4C, 0xAF, 0xF0)
    filter_text  = RGBColor(0xDC, 0xDC, 0xAA)
    filter_bg    = RGBColor(0x18, 0x18, 0x14)
    filter_bdr   = RGBColor(0xDC, 0xDC, 0xAA)
    hero_red     = RGBColor(0xF0, 0x60, 0x60)
    hero_green   = RGBColor(0x4C, 0xD4, 0x4C)
    hero_label   = RGBColor(0xC0, 0xC0, 0xD0)
    hero_vs      = RGBColor(0x60, 0x60, 0x70)
    tbl_header   = RGBColor(0x26, 0x4F, 0x78)
    tbl_hdr_text = RGBColor(0xFF, 0xFF, 0xFF)
    tbl_text     = RGBColor(0xD4, 0xD4, 0xD4)
    tbl_border   = RGBColor(0x40, 0x40, 0x50)
    tbl_alt_bg   = RGBColor(0x14, 0x14, 0x1E)
    pass_color   = RGBColor(0x6A, 0x99, 0x55)
    fail_color   = RGBColor(0xF4, 0x47, 0x47)
    dist_color   = RGBColor(0xB5, 0xCE, 0xA8)
    callout_bg   = RGBColor(0x08, 0x12, 0x1E)
    callout_bdr  = RGBColor(0x3A, 0x7C, 0xC0)
    callout_text = RGBColor(0xA0, 0xA0, 0xB8)
    legacy_hdr   = RGBColor(0xF4, 0x47, 0x47)
    approx_hdr   = RGBColor(0x6A, 0x99, 0x55)
    suffix       = "-dark"


# ─── Helpers ──────────────────────────────────────────────────────────────────

def add_textbox(slide, left, top, width, height):
    return slide.shapes.add_textbox(left, top, width, height)


def set_text(tf, text, size=14, bold=False, color=None, alignment=PP_ALIGN.LEFT,
             font_name=FONT):
    tf.clear()
    p = tf.paragraphs[0]
    p.alignment = alignment
    p.space_after = Pt(0)
    run = p.add_run()
    run.text = text
    run.font.size = Pt(size)
    run.font.bold = bold
    run.font.color.rgb = color
    run.font.name = font_name


def add_para(tf, text, size=14, bold=False, color=None, alignment=PP_ALIGN.LEFT,
             space_before=Pt(0), space_after=Pt(4), font_name=FONT):
    p = tf.add_paragraph()
    p.alignment = alignment
    p.space_before = space_before
    p.space_after = space_after
    run = p.add_run()
    run.text = text
    run.font.size = Pt(size)
    run.font.bold = bold
    run.font.color.rgb = color
    run.font.name = font_name
    return p


def add_rounded_rect(slide, left, top, width, height, fill_color, border_color=None):
    shape = slide.shapes.add_shape(5, left, top, width, height)
    shape.fill.solid()
    shape.fill.fore_color.rgb = fill_color
    if border_color:
        shape.line.color.rgb = border_color
        shape.line.width = Pt(1)
    else:
        shape.line.fill.background()
    return shape


def add_table(slide, left, top, rows_data, theme, col_widths):
    """Add a styled table to the slide."""
    n_rows = len(rows_data) + 1  # +1 for header
    n_cols = len(TABLE_HEADERS)
    tbl_shape = slide.shapes.add_table(n_rows, n_cols, left, top,
                                        Inches(sum(col_widths)), Inches(0.32 * n_rows))
    tbl = tbl_shape.table

    # Set column widths
    for i, w in enumerate(col_widths):
        tbl.columns[i].width = Inches(w)

    # Header row
    for i, hdr in enumerate(TABLE_HEADERS):
        cell = tbl.cell(0, i)
        cell.text = hdr
        cell.fill.solid()
        cell.fill.fore_color.rgb = theme.tbl_header
        p = cell.text_frame.paragraphs[0]
        p.font.size = Pt(12)
        p.font.bold = True
        p.font.color.rgb = theme.tbl_hdr_text
        p.font.name = FONT
        p.alignment = PP_ALIGN.LEFT
        cell.vertical_anchor = MSO_ANCHOR.MIDDLE

    # Data rows
    for r, (loan_id, loan_type, score, outcome, dist, passed) in enumerate(rows_data):
        row_idx = r + 1
        values = [str(loan_id), loan_type, str(score), outcome, dist,
                  "PASS" if passed else "FILTERED OUT"]
        for c, val in enumerate(values):
            cell = tbl.cell(row_idx, c)
            cell.text = val
            # Alternate row background
            if r % 2 == 1:
                cell.fill.solid()
                cell.fill.fore_color.rgb = theme.tbl_alt_bg
            else:
                cell.fill.background()
            p = cell.text_frame.paragraphs[0]
            p.font.size = Pt(11)
            p.font.name = FONT
            p.alignment = PP_ALIGN.LEFT
            cell.vertical_anchor = MSO_ANCHOR.MIDDLE

            # Color coding
            if c == 4:  # Distance
                p.font.color.rgb = theme.dist_color
                p.font.name = MONO
            elif c == 5:  # Result
                p.font.bold = True
                p.font.color.rgb = theme.pass_color if passed else theme.fail_color
            else:
                p.font.color.rgb = theme.tbl_text

    # Thin borders
    tbl_xml = tbl._tbl
    for cell_elem in tbl_xml.iter('{http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing}tc'):
        pass  # borders handled by default styling

    return tbl_shape


# ─── Build Slide ──────────────────────────────────────────────────────────────

def build_slide(theme):
    prs = Presentation()
    prs.slide_width = SLIDE_W
    prs.slide_height = SLIDE_H

    slide = prs.slides.add_slide(prs.slide_layouts[6])  # blank
    slide.background.fill.solid()
    slide.background.fill.fore_color.rgb = theme.bg

    # ── Title ──
    tb = add_textbox(slide, Inches(0.5), Inches(0.25), Inches(12.3), Inches(0.55))
    set_text(tb.text_frame,
             "Legacy CTE Post-filtering vs WITH APPROXIMATE",
             size=30, bold=True, color=theme.title_color)

    # ── Accent line ──
    line = slide.shapes.add_shape(1, Inches(0.5), Inches(0.80), Inches(12.3), Pt(2))
    line.fill.solid()
    line.fill.fore_color.rgb = theme.accent_line
    line.line.fill.background()

    # ── Search prompt box ──
    prompt_y = Inches(0.95)
    add_rounded_rect(slide, Inches(0.5), prompt_y, Inches(6.1), Inches(0.45),
                     fill_color=theme.prompt_bg, border_color=theme.prompt_bdr)
    tb_p = add_textbox(slide, Inches(0.60), prompt_y + Inches(0.05),
                       Inches(5.90), Inches(0.38))
    tb_p.text_frame.word_wrap = True
    set_text(tb_p.text_frame, f"Search: {SEARCH_PROMPT}", size=14, bold=False,
             color=theme.prompt_text, font_name=FONT)

    # ── Filter clause box ──
    add_rounded_rect(slide, Inches(6.83), prompt_y, Inches(6.0), Inches(0.45),
                     fill_color=theme.filter_bg, border_color=theme.filter_bdr)
    tb_f = add_textbox(slide, Inches(6.93), prompt_y + Inches(0.05),
                       Inches(5.80), Inches(0.38))
    set_text(tb_f.text_frame, FILTER_CLAUSE, size=14, bold=False,
             color=theme.filter_text, font_name=MONO)

    # ── Hero numbers: 0/5 vs 5/5 ──
    hero_y = Inches(1.60)

    # 0/5 — red (legacy)
    tb_h1 = add_textbox(slide, Inches(0.5), hero_y, Inches(5.5), Inches(1.10))
    set_text(tb_h1.text_frame, "0 / 5", size=64, bold=True,
             color=theme.hero_red, alignment=PP_ALIGN.CENTER)
    add_para(tb_h1.text_frame, "Legacy results qualifying", size=16, bold=False,
             color=theme.hero_label, alignment=PP_ALIGN.CENTER, space_before=Pt(2))

    # "vs" divider
    tb_vs = add_textbox(slide, Inches(5.5), hero_y + Inches(0.15), Inches(2.3), Inches(0.65))
    set_text(tb_vs.text_frame, "vs", size=32, bold=False,
             color=theme.hero_vs, alignment=PP_ALIGN.CENTER)

    # 5/5 — green (approximate)
    tb_h2 = add_textbox(slide, Inches(7.3), hero_y, Inches(5.5), Inches(1.10))
    set_text(tb_h2.text_frame, "5 / 5", size=64, bold=True,
             color=theme.hero_green, alignment=PP_ALIGN.CENTER)
    add_para(tb_h2.text_frame, "WITH APPROXIMATE qualifying", size=16, bold=False,
             color=theme.hero_label, alignment=PP_ALIGN.CENTER, space_before=Pt(2))

    # ── Table section headers ──
    tbl_label_y = Inches(2.90)

    tb_l1 = add_textbox(slide, Inches(0.5), tbl_label_y, Inches(5.8), Inches(0.38))
    set_text(tb_l1.text_frame,
             "Legacy (CTE Post-filter) — find 5 nearest, THEN filter",
             size=14, bold=True, color=theme.legacy_hdr)

    tb_l2 = add_textbox(slide, Inches(6.83), tbl_label_y, Inches(5.8), Inches(0.38))
    set_text(tb_l2.text_frame,
             "WITH APPROXIMATE — filter DURING DiskANN traversal",
             size=14, bold=True, color=theme.approx_hdr)

    # ── Tables side by side ──
    tbl_y = Inches(3.30)

    add_table(slide, Inches(0.5), tbl_y, LEGACY_ROWS, theme, COL_WIDTHS_IN)
    add_table(slide, Inches(6.83), tbl_y, APPROX_ROWS, theme, COL_WIDTHS_IN)

    # ── Callout box at bottom ──
    callout_y = Inches(5.35)
    add_rounded_rect(slide, Inches(0.5), callout_y, Inches(12.3), Inches(0.85),
                     fill_color=theme.callout_bg, border_color=theme.callout_bdr)
    tb_c = add_textbox(slide, Inches(0.7), callout_y + Inches(0.10),
                       Inches(11.9), Inches(0.70))
    tb_c.text_frame.word_wrap = True
    set_text(tb_c.text_frame, CALLOUT, size=14, bold=False,
             color=theme.callout_text, alignment=PP_ALIGN.CENTER)

    # ── Save ──
    out_dir = os.path.dirname(os.path.abspath(__file__))
    out_path = os.path.join(out_dir, f"legacy-vs-approximate-slide{theme.suffix}.pptx")
    prs.save(out_path)
    print(f"Saved: {out_path}")


if __name__ == "__main__":
    build_slide(LightTheme)
    build_slide(DarkTheme)
