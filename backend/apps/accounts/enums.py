from django.db import models


class Role(models.TextChoices):
    ADMIN = "admin", "Администратор"
    EMPLOYEE = "employee", "Сотрудник"


class MasterGroup(models.TextChoices):
    PRIMARY = "primary", "Основные мастера"
    STREET = "street", "Уличный мастер"
    WORKSHOP = "workshop", "Мастера Цеха"


class OtpPurpose(models.TextChoices):
    ACTIVATE = "activate", "Активация"
    LOGIN = "login", "Вход с нового устройства"
    RESET_PASSWORD = "reset_password", "Сброс пароля"
