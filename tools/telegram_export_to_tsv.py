#!/usr/bin/env python3
"""Convert a Telegram Desktop channel export (result.json) into the replay
file used by TelegramSignal.mq5 in the MT5 Strategy Tester.

Each signal is rewritten in the EA's format, other messages are dropped:
    "Sell XAUUSD Now@3651.90\n\nSl@3667.37\nTp-1@3632\nTp-2@3587"
    -> "xauusd sell now SL 3668 TP 3632 TP 3587"

Output: one line per signal, sorted by time:
    <broker server time YYYY.MM.DD HH:MM:SS> TAB <message id> TAB <signal>
"""
import argparse
import json
import re
import sys
from collections import Counter
from datetime import datetime, timedelta, timezone
from decimal import ROUND_CEILING, ROUND_FLOOR, Decimal
from zoneinfo import ZoneInfo

CURRENCIES = ("USD|EUR|GBP|JPY|CHF|AUD|NZD|CAD|XAU|XAG|SGD|HKD|NOK|SEK|DKK|ZAR|MXN|TRY|PLN|CNH|BTC|ETH")
PAIR_RE = re.compile(rf"\b((?:{CURRENCIES})(?:{CURRENCIES}))\b", re.I)
SIDE_RE = re.compile(r"\b(buy|long|sell|short)\b", re.I)
KIND_RE = re.compile(r"\b(?:buy|long|sell|short)\s+(?:\w+\s+)?(limit|stop)\b(?!\s*loss)", re.I)
NUM = r"(\d+(?:\.\d+)?)"
# "Risk" also names the SL; reject "Risk 1%" / "Risk 1:2" by refusing a number followed by % or :.
SL_RE = re.compile(rf"\b(?:sl|stop\s*loss|risk)\s*[:@=\-]?\s*{NUM}(?![\d.]|\s*[%:])", re.I)
# Optional TP index ("Tp-1@3632", "TP2: 3587") before the price.
TP_RE = re.compile(rf"\b(?:tp|take\s*profit)\s*(?:-?\s*\d{{1,2}}\b)?\s*[:@=\-]?\s*{NUM}", re.I)
TAG_RE = re.compile(r"\b(?:sl|tp|stop\s*loss|take\s*profit|risk)", re.I)
PRICE_RE = re.compile(r"(?<![\w.])\d+(?:\.\d+)?")


def flatten_text(text):
    if isinstance(text, str):
        return text
    return "".join(p if isinstance(p, str) else p.get("text", "") for p in text)


def find_symbol(text, aliases):
    m = PAIR_RE.search(text)
    if m:
        return m.group(1).lower()
    for name, symbol in aliases.items():
        if re.search(rf"\b{re.escape(name)}\b", text, re.I):
            return symbol.lower()
    return ""


def round_sl(price, side, step):
    # A step above 0.1 % of the price would distort the stop (e.g. step 1 on EURUSD).
    if step <= 0 or step > Decimal(price) / 1000:
        return price
    mode = ROUND_CEILING if side == "sell" else ROUND_FLOOR
    return str((Decimal(price) / step).to_integral_value(rounding=mode) * step)


def normalize_signal(text, aliases, sl_step):
    """Return (signal, None) or (None, reason it was dropped)."""
    sides = {"buy" if s.lower() in ("buy", "long") else "sell" for s in SIDE_RE.findall(text)}
    if len(sides) != 1:
        return None, "not a signal" if not sides else "buy and sell"
    side = sides.pop()

    sl = SL_RE.search(text)
    if not sl:
        print("No SL found in text:", text)
        return None, "no SL"
    tps = TP_RE.findall(text)

    tag = TAG_RE.search(text)
    entry = PRICE_RE.search(text[:tag.start()] if tag else text)
    entry = entry.group(0) if entry else ""
    if entry:
        above = float(sl.group(1)) > float(entry)
        if above != (side == "sell"):
            return None, "SL on wrong side of entry"

    kind = KIND_RE.search(text)
    kind = kind.group(1).lower() if kind else "now"
    if kind != "now" and not entry:
        return None, "pending without entry"

    parts = [find_symbol(text, aliases), side, kind]
    if kind != "now":
        parts += ["@", entry]
    parts += ["SL", round_sl(sl.group(1), side, sl_step)]
    for tp in tps:
        parts += ["TP", tp]
    return " ".join(p for p in parts if p), None


def message_utc(m):
    if "date_unixtime" in m:
        return datetime.fromtimestamp(int(m["date_unixtime"]), timezone.utc)
    # Old exports: naive local time of the machine that made the export.
    return datetime.fromisoformat(m["date"]).astimezone(timezone.utc)


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("export", help="result.json from Telegram Desktop (Export chat history, format JSON)")
    ap.add_argument("output", help="output file, copy it to <Terminal>/Common/Files")
    ap.add_argument("--server-tz", default="UTC",
                    help="IANA time zone of the broker server clock (default UTC)")
    ap.add_argument("--extra-hours", type=int, default=0,
                    help="hours added after --server-tz; GMT+2/+3 (New York close) brokers: "
                         "--server-tz America/New_York --extra-hours 7")
    ap.add_argument("--drop-edited", action="store_true",
                    help="skip messages edited after posting (the export only has the final text)")
    ap.add_argument("--from", dest="date_from", help="first server date to include, YYYY-MM-DD")
    ap.add_argument("--to", dest="date_to", help="last server date to include, YYYY-MM-DD")
    ap.add_argument("--sl-step", type=Decimal, default=Decimal("1"),
                    help="round the SL away from the entry to this step (default 1); "
                         "skipped where the step is above 0.1%% of the price, 0 = no rounding")
    ap.add_argument("--alias", action="append", default=[], metavar="NAME=SYMBOL",
                    help="map a name used in the channel to a symbol, e.g. --alias US30=US30 "
                         "(built in: GOLD=XAUUSD, SILVER=XAGUSD)")
    args = ap.parse_args()

    aliases = {"GOLD": "XAUUSD", "SILVER": "XAGUSD"}
    for a in args.alias:
        name, _, symbol = a.partition("=")
        if not name or not symbol:
            ap.error(f"--alias needs NAME=SYMBOL, got {a!r}")
        aliases[name.strip()] = symbol.strip()

    with open(args.export, encoding="utf-8") as f:
        data = json.load(f)

    tz = ZoneInfo(args.server_tz)
    shift = timedelta(hours=args.extra_hours)
    rows, edited, dropped = [], 0, Counter()
    for m in data.get("messages", []):
        if m.get("type") != "message":
            continue
        text = flatten_text(m.get("text", "")).strip()
        if not text:
            continue
        if "edited" in m:
            edited += 1
            if args.drop_edited:
                continue
        server = message_utc(m).astimezone(tz).replace(tzinfo=None) + shift
        day = server.strftime("%Y-%m-%d")
        if (args.date_from and day < args.date_from) or (args.date_to and day > args.date_to):
            continue
        signal, reason = normalize_signal(text, aliases, args.sl_step)
        if signal is None:
            dropped[reason] += 1
            continue
        rows.append((server, m["id"], signal))

    rows.sort(key=lambda r: (r[0], r[1]))
    with open(args.output, "w", encoding="utf-8", newline="\n") as f:
        f.write("time\tid\ttext\n")
        for t, mid, txt in rows:
            f.write(f"{t:%Y.%m.%d %H:%M:%S}\t{mid}\t{txt}\n")

    print(f"{len(rows)} signals written to {args.output}; "
          f"{edited} edited messages {'dropped' if args.drop_edited else 'kept'}.",
          file=sys.stderr)
    for reason, n in dropped.most_common():
        print(f"  dropped {n}: {reason}", file=sys.stderr)
    if rows:
        print(f"Range: {rows[0][0]} .. {rows[-1][0]} (server time)", file=sys.stderr)


if __name__ == "__main__":
    main()
