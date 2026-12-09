import re
from decimal import Decimal

_NUMBER = r"\d+(?:[.,]\d+)?"
_UNIT = r"(?:пог\.?\s*м(?:етр(?:а|ов|ы)?)?|погонн\w*\s+метр(?:а|ов|ы)?|метр(?:а|ов|ы)?|м)(?![\w²³])"
_LENGTH = re.compile(rf"(?<![\w.,])(?P<value>{_NUMBER})\s*{_UNIT}", re.IGNORECASE)
_TOTAL = re.compile(r"(?:итого|всего|общ\w*\s+(?:метраж|длина|протяжённость))\s*[:=—-]?\s*$", re.IGNORECASE)
_AMBIGUOUS = re.compile(rf"{_NUMBER}\s*(?:[×xх*–—-]|до)\s*$|(?:высота|ширина|глубина)\s*[:=—-]?\s*$",
                        re.IGNORECASE)
_NON_LENGTH = re.compile(r"^\s*(?:[²³]|\^[23]\b|[23]\b|[×xх*]\s*\d|кв\b|квадрат|куб|в\s+(?:высоту|ширину|глубину)\b)", re.IGNORECASE)


def described_length(description):
    lengths = []
    totals = []
    uncertain = False
    for match in _LENGTH.finditer(description):
        before = description[max(0, match.start() - 70):match.start()]
        after = description[match.end():]
        if _NON_LENGTH.match(after):
            continue
        if _AMBIGUOUS.search(before) or after.lstrip().startswith(("?", "±")):
            uncertain = True
            continue
        value = Decimal(match["value"].replace(",", "."))
        lengths.append(value)
        if _TOTAL.search(before):
            totals.append(value)
    if len(totals) == 1:
        return totals[0], "counted"
    if len(lengths) == 1 and not uncertain:
        return lengths[0], "counted"
    if lengths or uncertain:
        return None, "ambiguous"
    return None, "missing"


def sum_described_lengths(orders):
    amount = Decimal(0)
    counts = {"counted": 0, "ambiguous": 0, "missing": 0}
    examples = []
    rows = orders.values_list("number", "length_meters", "description")
    for number, length_meters, description in rows.iterator(chunk_size=500):
        if length_meters is None:
            value, status = described_length(description)
        else:
            value, status = length_meters, "counted"
        counts[status] += 1
        if value is not None:
            amount += value
            if len(examples) < 10:
                examples.append({"order_number": number, "meters": value})
    return {"confirmed_meters": amount, **counts, "examples": examples,
            "source": "Поле метража заказа. Если пусто, использовано однозначное значение из описания."}
