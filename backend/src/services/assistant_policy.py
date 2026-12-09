"""Server-side checks for references and timetable claims in assistant answers."""

import re
import unicodedata
from collections.abc import Sequence
from urllib.parse import urlsplit

from src.models import Contact, KbArticle

_OFFICIAL_DOMAINS = ("sfedu.ru", "econ-sfedu.ru")
_SCHEDULE_URL = "https://sfedu.ru/s7/schedule?esEsId=10000000000000&tfTfId=1"
SCHEDULE_ANSWER = (
    "Выберите свою группу на экране «Расписание». Даты и время экзаменов "
    "и консультаций смотрите в разделе «Экзамены». Если даты пока нет "
    f"в приложении, проверьте расписание ЮФУ или уточните её в деканате.\n{_SCHEDULE_URL}"
)

_DOMAIN = r"(?:[a-zа-яё0-9-]+\.)+[a-zа-яё]{2,63}\b"
_ADDRESS = re.compile(rf"[\w.+-]+@{_DOMAIN}", re.IGNORECASE)
_LINK_CHAR = r"""[^\s<>"'«»\[\](){}\\]"""
_REFERENCE = re.compile(
    rf"(?<![\w@])(?:(?:[a-z][a-z0-9+.-]*://|https?:|mailto:|//){_LINK_CHAR}+"
    rf"|{_ADDRESS.pattern}|{_DOMAIN}(?::[0-9]+)?(?:[/?#]{_LINK_CHAR}*)?)",
    re.IGNORECASE,
)

_SCHEDULE_TOPIC = re.compile(
    r"\b(?:экзамен\w*|зач[её]т\w*|сесси\w*|консультаци\w*|пересдач\w*|"
    r"заняти\w*|пар[аыуеой]?)\b",
    re.IGNORECASE,
)
_SCHEDULE_REQUEST = re.compile(
    r"\b(?:когда|во сколько|на какое число|какого числа|какого дня|"
    r"дат[ауые]|время|времени|расписани\w*|график\w*|ближайш\w*)\b",
    re.IGNORECASE,
)
_CALENDAR_VALUE = re.compile(
    r"(?<![\d.])(?:\d{1,2}:\d{2}|\d{1,2}[./-]\d{1,2}(?:[./-]\d{2,4})?|"
    r"\d{4}-\d{2}-\d{2})(?!\d)"
    r"|\b(?:январ\w*|феврал\w*|март\w*|апрел\w*|ма[йяе]|июн\w*|июл\w*|"
    r"август\w*|сентябр\w*|октябр\w*|ноябр\w*|декабр\w*|"
    r"понедельник\w*|вторник\w*|среду|четверг\w*|пятниц\w*|суббот\w*|"
    r"воскресень\w*|сегодня|завтра|послезавтра)\b",
    re.IGNORECASE,
)


def is_schedule_question(question: str) -> bool:
    return bool(_SCHEDULE_TOPIC.search(question) and _SCHEDULE_REQUEST.search(question))


def has_schedule_claim(answer: str, question: str) -> bool:
    return bool(
        _CALENDAR_VALUE.search(answer)
        and (_SCHEDULE_TOPIC.search(answer) or _SCHEDULE_TOPIC.search(question))
    )


def _references_in(text: str) -> set[str]:
    return {match[0].rstrip(".,;:!?") for match in _REFERENCE.finditer(text)}


def _canonical_reference(reference: str) -> str:
    if _ADDRESS.fullmatch(reference):
        return reference.casefold()
    if "://" not in reference and not reference.startswith("//"):
        return f"https://{reference}"
    return reference


def _is_official_reference(reference: str) -> bool:
    if _ADDRESS.fullmatch(reference):
        host = reference.rsplit("@", 1)[1]
    else:
        try:
            url = urlsplit(reference)
        except ValueError:
            return False
        host = url.hostname or ""
        if url.scheme != "https" or url.netloc.casefold() != host:
            return False
    return any(host == domain or host.endswith(f".{domain}") for domain in _OFFICIAL_DOMAINS)


def has_verified_references(
    answer: str, articles: Sequence[KbArticle], contacts: Sequence[Contact]
) -> bool:
    if any(unicodedata.category(char) == "Cf" for char in answer):
        return False
    candidates = _references_in(answer)
    if not candidates:
        return True
    approved = {
        reference
        for article in articles
        for raw in _references_in(article.body_md)
        if _is_official_reference(reference := _canonical_reference(raw))
    }
    approved.update(
        c.email.casefold() for c in contacts if c.email and _ADDRESS.fullmatch(c.email)
    )
    return all(_canonical_reference(raw) in approved for raw in candidates)
