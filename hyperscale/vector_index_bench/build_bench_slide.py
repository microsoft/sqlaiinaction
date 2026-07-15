#!/usr/bin/env python3
"""
Generate light + dark mode PowerPoint slides for Demo 3 — Vector Index Build Benchmark.
Uses bar charts for build time and index size comparisons with a hero speedup number.
"""

from pptx import Presentation
from pptx.util import Inches, Pt, Emu
from pptx.dml.color import RGBColor
from pptx.enum.text import PP_ALIGN
from pptx.chart.data import CategoryChartData
from pptx.enum.chart import XL_CHART_TYPE, XL_LABEL_POSITION
from pptx.oxml.ns import qn
from lxml import etree
import os

SLIDE_W = Inches(13.333)
SLIDE_H = Inches(7.5)
FONT = "Segoe UI"

# ─── Benchmark Data ───────────────────────────────────────────────────────────
# V1 DiskANN index vs new index with quantization (FP32 benchmark)

HERO_NUMBER = "6.0×"
HERO_LABEL  = "faster DiskANN vector index build with quantization"

V1_TIME_MIN  = 17.2
NEW_TIME_MIN = 2.9
V1_SIZE_MB   = 261.57
NEW_SIZE_MB  = 721.48

DETAIL_ITEMS = [
    ("1,000,000", "vectors indexed (1536-dim float32)"),
    ("MAXDOP 16", "identical parallelism — fair comparison"),
    ("14.3 min",  "saved per 1M-row index build"),
    ("DML",       "supported on indexes with quantization"),
]

FOOTNOTE = "Data source: 1M vectors from OpenAI text-embedding-ada-002 (1536 dimensions, float32)"
FOOTNOTE_ATTR = "github.com/zilliztech/VectorDBBench — OpenAI Large benchmark dataset"


# ─── Color Themes ─────────────────────────────────────────────────────────────

class LightTheme:
    bg           = RGBColor(0xFF, 0xFF, 0xFF)
    title_color  = RGBColor(0x00, 0x78, 0xD4)
    subtitle     = RGBColor(0x66, 0x66, 0x66)
    accent_line  = RGBColor(0x00, 0x78, 0xD4)
    hero_number  = RGBColor(0x00, 0x78, 0xD4)
    hero_label   = RGBColor(0x33, 0x33, 0x33)
    detail_num   = RGBColor(0x00, 0x5A, 0x9E)
    detail_text  = RGBColor(0x55, 0x55, 0x55)
    quote_bg     = RGBColor(0xDE, 0xEC, 0xF9)
    quote_border = RGBColor(0x00, 0x78, 0xD4)
    quote_text   = RGBColor(0x33, 0x33, 0x33)
    quote_attr   = RGBColor(0x00, 0x5A, 0x9E)
    bar_old      = RGBColor(0xD1, 0x3A, 0x3A)
    bar_new      = RGBColor(0x10, 0x7C, 0x10)
    chart_text   = RGBColor(0x33, 0x33, 0x33)
    chart_grid   = RGBColor(0xD0, 0xD0, 0xD0)
    chart_title  = RGBColor(0x33, 0x33, 0x33)
    suffix       = ""


class DarkTheme:
    bg           = RGBColor(0x00, 0x00, 0x00)
    title_color  = RGBColor(0x4C, 0xAF, 0xF0)
    subtitle     = RGBColor(0xA0, 0xA0, 0xB8)
    accent_line  = RGBColor(0x4C, 0xAF, 0xF0)
    hero_number  = RGBColor(0x4C, 0xAF, 0xF0)
    hero_label   = RGBColor(0xE8, 0xE8, 0xF0)
    detail_num   = RGBColor(0x4C, 0xAF, 0xF0)
    detail_text  = RGBColor(0xA0, 0xA0, 0xB8)
    quote_bg     = RGBColor(0x08, 0x12, 0x1E)
    quote_border = RGBColor(0x3A, 0x7C, 0xC0)
    quote_text   = RGBColor(0xA0, 0xA0, 0xB8)
    quote_attr   = RGBColor(0x4C, 0xAF, 0xF0)
    bar_old      = RGBColor(0xF0, 0x60, 0x60)
    bar_new      = RGBColor(0x4C, 0xD4, 0x4C)
    chart_text   = RGBColor(0xC0, 0xC0, 0xD0)
    chart_grid   = RGBColor(0x30, 0x30, 0x40)
    chart_title  = RGBColor(0xE8, 0xE8, 0xF0)
    suffix       = "-dark"


# ─── Helpers ──────────────────────────────────────────────────────────────────

def add_textbox(slide, left, top, width, height):
    return slide.shapes.add_textbox(left, top, width, height)


def set_text(tf, text, size=14, bold=False, color=None, alignment=PP_ALIGN.LEFT):
    tf.clear()
    p = tf.paragraphs[0]
    p.alignment = alignment
    p.space_after = Pt(0)
    run = p.add_run()
    run.text = text
    run.font.size = Pt(size)
    run.font.bold = bold
    run.font.color.rgb = color
    run.font.name = FONT


def add_para(tf, text, size=14, bold=False, color=None, alignment=PP_ALIGN.LEFT,
             space_before=Pt(0), space_after=Pt(4)):
    p = tf.add_paragraph()
    p.alignment = alignment
    p.space_before = space_before
    p.space_after = space_after
    run = p.add_run()
    run.text = text
    run.font.size = Pt(size)
    run.font.bold = bold
    run.font.color.rgb = color
    run.font.name = FONT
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


def style_chart(chart, theme, value_axis_title):
    """Apply theme styling to a bar chart."""
    chart.has_legend = False
    plot = chart.plots[0]
    plot.gap_width = 120

    # Value axis
    va = chart.value_axis
    va.has_title = True
    va.axis_title.text_frame.paragraphs[0].text = value_axis_title
    for attr in ('size', 'color', 'name'):
        f = va.axis_title.text_frame.paragraphs[0].font
        f.size = Pt(11)
        f.color.rgb = theme.chart_text
        f.name = FONT
    va.major_gridlines.format.line.color.rgb = theme.chart_grid
    va.tick_labels.font.size = Pt(11)
    va.tick_labels.font.color.rgb = theme.chart_text
    va.tick_labels.font.name = FONT
    va.format.line.color.rgb = theme.chart_grid

    # Category axis
    ca = chart.category_axis
    ca.tick_labels.font.size = Pt(12)
    ca.tick_labels.font.color.rgb = theme.chart_text
    ca.tick_labels.font.bold = True
    ca.tick_labels.font.name = FONT
    ca.format.line.color.rgb = theme.chart_grid

    # Data labels on bars
    plot.has_data_labels = True
    dl = plot.data_labels
    dl.font.size = Pt(14)
    dl.font.bold = True
    dl.font.color.rgb = theme.chart_text
    dl.font.name = FONT
    dl.number_format = '#,##0.0'
    dl.label_position = XL_LABEL_POSITION.OUTSIDE_END

    # Make plot area transparent so slide bg shows through
    plot_area = chart.element.find(qn('c:plotArea'))
    if plot_area is not None:
        sp_pr = plot_area.find(qn('c:spPr'))
        if sp_pr is None:
            sp_pr = etree.SubElement(plot_area, qn('c:spPr'))
        if sp_pr.find(qn('a:noFill')) is None:
            etree.SubElement(sp_pr, qn('a:noFill'))


def color_bars(chart, theme):
    """Color first bar OLD (red), second bar NEW (green)."""
    series = chart.series[0]
    for idx, clr in enumerate([theme.bar_old, theme.bar_new]):
        pt = series.points[idx]
        pt.format.fill.solid()
        pt.format.fill.fore_color.rgb = clr


# ─── Build Slide ──────────────────────────────────────────────────────────────

def build_slide(theme):
    prs = Presentation()
    prs.slide_width = SLIDE_W
    prs.slide_height = SLIDE_H

    slide = prs.slides.add_slide(prs.slide_layouts[6])  # blank
    slide.background.fill.solid()
    slide.background.fill.fore_color.rgb = theme.bg

    # ── Title ──
    tb = add_textbox(slide, Inches(0.6), Inches(0.2), Inches(12), Inches(0.55))
    set_text(tb.text_frame, "Vector Index Build Benchmark — DiskANN Quantization",
             size=28, bold=True, color=theme.title_color)

    # ── Subtitle ──
    tb2 = add_textbox(slide, Inches(0.6), Inches(0.7), Inches(12), Inches(0.35))
    tb2.text_frame.word_wrap = True
    set_text(tb2.text_frame,
             "1M vectors (1536-dim float32)  •  DiskANN cosine  •  MAXDOP 16",
             size=14, color=theme.subtitle)

    # ── Accent line ──
    line = slide.shapes.add_shape(1, Inches(0.6), Inches(1.1), Inches(12.1), Pt(3))
    line.fill.solid()
    line.fill.fore_color.rgb = theme.accent_line
    line.line.fill.background()

    # ── Hero number — centered ──
    tb_hero = add_textbox(slide, Inches(0.6), Inches(1.25), Inches(12.1), Inches(0.9))
    tb_hero.text_frame.word_wrap = True
    set_text(tb_hero.text_frame, HERO_NUMBER, size=64, bold=True,
             color=theme.hero_number, alignment=PP_ALIGN.CENTER)

    # ── Bar Chart: Build Time (left) ──
    chart_top = Inches(2.55)
    chart_h = Inches(2.9)

    time_data = CategoryChartData()
    time_data.categories = ['V1 Index', 'Index w/ Quantization']
    time_data.add_series('Build Time', (V1_TIME_MIN, NEW_TIME_MIN))

    time_shape = slide.shapes.add_chart(
        XL_CHART_TYPE.COLUMN_CLUSTERED,
        Inches(0.6), chart_top, Inches(5.6), chart_h, time_data
    )
    tb_ct1 = add_textbox(slide, Inches(0.6), chart_top - Inches(0.3), Inches(5.6), Inches(0.3))
    set_text(tb_ct1.text_frame, "Index Build Time", size=16, bold=True,
             color=theme.chart_title, alignment=PP_ALIGN.CENTER)
    style_chart(time_shape.chart, theme, "Minutes")
    color_bars(time_shape.chart, theme)

    # ── Bar Chart: Index Size (right) ──
    size_data = CategoryChartData()
    size_data.categories = ['V1 Index', 'Index w/ Quantization']
    size_data.add_series('Index Size', (V1_SIZE_MB, NEW_SIZE_MB))

    size_shape = slide.shapes.add_chart(
        XL_CHART_TYPE.COLUMN_CLUSTERED,
        Inches(6.8), chart_top, Inches(5.6), chart_h, size_data
    )
    tb_ct2 = add_textbox(slide, Inches(6.8), chart_top - Inches(0.3), Inches(5.6), Inches(0.3))
    set_text(tb_ct2.text_frame, "Index Size on Disk", size=16, bold=True,
             color=theme.chart_title, alignment=PP_ALIGN.CENTER)
    style_chart(size_shape.chart, theme, "MB")
    color_bars(size_shape.chart, theme)

    # ── Detail callouts row ──
    detail_top = Inches(5.65)
    item_w = Inches(2.9)
    for i, (num, desc) in enumerate(DETAIL_ITEMS):
        x = Inches(0.6) + i * (item_w + Inches(0.15))
        tb_d = add_textbox(slide, x, detail_top, item_w, Inches(0.55))
        tb_d.text_frame.word_wrap = True
        set_text(tb_d.text_frame, num, size=18, bold=True,
                 color=theme.detail_num, alignment=PP_ALIGN.CENTER)
        add_para(tb_d.text_frame, desc, size=11, bold=False,
                 color=theme.detail_text, alignment=PP_ALIGN.CENTER,
                 space_before=Pt(2), space_after=Pt(0))

    # \u2500\u2500 Footnote at bottom \u2500\u2500
    quote_top = Inches(6.3)
    add_rounded_rect(slide, Inches(0.6), quote_top, Inches(12.1), Inches(1.0),
                     fill_color=theme.quote_bg, border_color=theme.quote_border)

    tb_q = add_textbox(slide, Inches(0.9), quote_top + Inches(0.12), Inches(11.5), Inches(0.7))
    tb_q.text_frame.word_wrap = True
    set_text(tb_q.text_frame, FOOTNOTE, size=13, bold=False,
             color=theme.quote_text, alignment=PP_ALIGN.CENTER)
    add_para(tb_q.text_frame, FOOTNOTE_ATTR, size=11, bold=False,
             color=theme.quote_attr, alignment=PP_ALIGN.CENTER, space_before=Pt(4))

    # ── Save ──
    out_dir = os.path.dirname(os.path.abspath(__file__))
    out_path = os.path.join(out_dir, f"vector-bench-slide{theme.suffix}.pptx")
    prs.save(out_path)
    print(f"Saved: {out_path}")


if __name__ == "__main__":
    build_slide(LightTheme)
    build_slide(DarkTheme)
