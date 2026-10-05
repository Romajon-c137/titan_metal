import re


def client_name(value):
    # Imported WhatsApp contacts can use their phone number as a display name.
    value = re.sub(r"\+?\d[\d\s().-]{6,}\d", "", value or "").strip(" ·-+")
    return value or "Клиент"


def hide_client_phone(text, phone):
    if not isinstance(text, str) or not phone:
        return text
    digits = re.sub(r"\D", "", phone.split("@")[0])
    if len(digits) < 7:
        return text
    pattern = r"\+?" + r"[\s().-]*".join(digits)
    return re.sub(pattern, "[номер скрыт]", text)
