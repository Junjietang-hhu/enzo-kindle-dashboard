"""Draw fixed e-ink panels; Kindle Lua fills dates, events and weather."""

import sys
from pathlib import Path

from PIL import Image, ImageDraw

HERE = Path(__file__).resolve().parent
PROJECT = HERE.parent
sys.path.insert(0, str(PROJECT))
from native_frame import W, H, PAPER, INK, SOFT, RULE, line, text, weather_icon  # noqa: E402

OUT = HERE / "assets"
OUT.mkdir(exist_ok=True)


def base(view):
    image = Image.new("L", (W, H), PAPER)
    draw = ImageDraw.Draw(image)
    text(draw, (58, 29), "ENZO / 打工表", 26)
    draw.rounded_rectangle((912, 27, 1014, 79), radius=7, outline=INK, width=2)
    text(draw, (963, 53), "退出", 23, anchor="mm")
    line(draw, 94, width=3, color=INK)
    line(draw, 216, width=2, color=INK)
    if view in ("day", "week", "month"):
        for x, arrow in ((864, "‹"), (948, "›")):
            draw.rectangle((x, 255, x + 67, 322), outline=RULE, width=2)
            text(draw, (x + 34, 288), arrow, 43, anchor="mm")
    line(draw, 339)
    line(draw, 1335, width=3, color=INK)
    active = {"day": 0, "week": 1, "month": 2, "mail": 3, "mail-detail": 3}[view]
    for index, label in enumerate(("日", "周", "月", "邮件")):
        x = 58 + index * 239
        if index == active:
            draw.rectangle((x, 1335, x + 239, 1343), fill=INK)
        text(draw, (x + 119, 1365), label, 41 if index == 3 else 45,
             INK if index == active else SOFT,
             anchor="ma")
    return image, draw


def day():
    image, draw = base("day")
    text(draw, (58, 236), "DAY", 20, SOFT)
    text(draw, (58, 363), "天气 · 上海", 25, SOFT)
    draw.line((345, 365, 345, 590), fill=RULE, width=2)
    text(draw, (632, 363), "下一场", 26)
    line(draw, 620)
    text(draw, (58, 646), "当日安排", 30)
    text(draw, (252, 654), "DAILY AGENDA", 20, SOFT, mono=True)
    line(draw, 700, width=3, color=INK)
    for index in range(5):
        line(draw, 708 + (index + 1) * 112 - 2)
    text(draw, (58, 1284), "邮件", 27)
    text(draw, (980, 1284), "↗", 28, anchor="ra")
    image.save(OUT / "template-day.png", optimize=True)
    image.save(OUT / "template-day.pgm")


def week():
    image, draw = base("week")
    text(draw, (58, 236), "WEEK", 20, SOFT)
    for index in range(7):
        y = 353 + index * 132
        draw.line((225, y + 12, 225, y + 111), fill=RULE, width=2)
        line(draw, y + 129)
    image.save(OUT / "template-week.png", optimize=True)
    image.save(OUT / "template-week.pgm")


def month():
    image, draw = base("month")
    text(draw, (58, 236), "MONTH / 点击日期查看日程", 20, SOFT)
    for index, label in enumerate("一二三四五六日"):
        text(draw, (58 + index * 136 + 68, 365), label, 24, anchor="ma")
    line(draw, 407)
    for row in range(6):
        y = 411 + row * 137 + 135
        line(draw, y, width=1, color=205)
    line(draw, 1315)
    image.save(OUT / "template-month.png", optimize=True)
    image.save(OUT / "template-month.pgm")


def mail():
    image, draw = base("mail")
    text(draw, (58, 236), "INBOX · 飞书邮箱", 20, SOFT)
    draw.rectangle((58, 360, 241, 416), outline=RULE, width=2)
    draw.rectangle((253, 360, 440, 416), outline=RULE, width=2)
    text(draw, (990, 371), "刷新", 25, anchor="ra")
    for index in range(6):
        line(draw, 436 + (index + 1) * 143, width=1, color=RULE)
    image.save(OUT / "template-mail.png", optimize=True)
    image.save(OUT / "template-mail.pgm")


def mail_detail():
    image, draw = base("mail-detail")
    text(draw, (58, 236), "MAIL / 阅读", 20, SOFT)
    text(draw, (58, 368), "‹  返回收件箱", 29)
    line(draw, 426, width=2, color=INK)
    line(draw, 689, width=1, color=RULE)
    image.save(OUT / "template-mail-detail.png", optimize=True)
    image.save(OUT / "template-mail-detail.pgm")


def icons():
    for kind in ("sun", "cloud", "overcast", "rain", "snow", "fog", "thunder"):
        image = Image.new("L", (190, 145), PAPER)
        weather_icon(ImageDraw.Draw(image), 0, 0, kind)
        image.save(OUT / f"weather-{kind}.png", optimize=True)
        image.save(OUT / f"weather-{kind}.pgm")


if __name__ == "__main__":
    day()
    week()
    month()
    mail()
    mail_detail()
    icons()
    print("Kindle templates ready")
