import json

from src.models import Contact, KbArticle
from src.services.assistant import INSTRUCTION, build_reference_context


def _articles():
    return [
        KbArticle(slug="stipendiya", title="Стипендия", body_md="Выплата 25 числа."),
        KbArticle(slug="peresdacha", title="Пересдача", body_md="Две попытки."),
        KbArticle(slug="spravka", title="Справка", body_md="Три рабочих дня."),
    ]


def _contacts():
    return [
        Contact(
            id=2,
            section="Деканат",
            name="Сидорова О. Н.",
            role="Методист",
            office="204",
            office_hours="Пн–Пт 9:00–17:00",
        ),
        Contact(
            id=1,
            section="Деканат",
            name="Иванова Е. П.",
            role="Декан",
            office="203",
            email="dekan.econ@sfedu.ru",
            phone="+7 863 000-00-00",
        ),
    ]


def test_context_contains_articles():
    context = json.loads(build_reference_context(_articles(), _contacts()))

    assert context["articles"] == [
        {"title": article.title, "body": article.body_md}
        for article in sorted(_articles(), key=lambda article: article.slug)
    ]


def test_context_contains_contacts():
    context = build_reference_context(_articles(), _contacts())

    assert "Иванова Е. П." in context
    assert "Декан" in context
    assert "dekan.econ@sfedu.ru" in context
    assert "+7 863 000-00-00" in context
    assert "204" in context
    assert "Пн–Пт 9:00–17:00" in context


def test_contacts_sorted_by_section_and_id():
    context = build_reference_context(_articles(), _contacts())

    assert context.index("Иванова Е. П.") < context.index("Сидорова О. Н.")


def test_context_is_byte_stable():
    first = build_reference_context(_articles(), _contacts())
    second = build_reference_context(_articles()[::-1], _contacts()[::-1])

    assert first == second


def test_prompt_has_instruction():
    assert "русском" in INSTRUCTION
    assert "базы знаний" in INSTRUCTION
    assert "деканат" in INSTRUCTION.lower()


def test_prompt_forbids_markdown_formatting():
    # Приложение показывает ответ обычным Text — Markdown-разметка была бы видна
    # буквально (** вместо жирного).
    assert "Markdown" in INSTRUCTION
    assert "**" in INSTRUCTION


def test_prompt_points_to_official_sources():
    assert "econ-sfedu.ru" in INSTRUCTION
    assert "sfedu.ru" in INSTRUCTION
