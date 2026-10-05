from django.db import models


class OrderStatus(models.TextChoices):
    NEW = "new", "Новый"
    IN_PROGRESS = "in_progress", "В работе"
    REVIEW = "review", "На проверке"
    COMPLETED = "completed", "Завершён"
    CANCELLED = "cancelled", "Отменён"


class OrderAction(models.TextChoices):
    CREATE = "create"
    EDIT = "edit"
    TAKE = "take"
    ASSIGN = "assign"
    UNASSIGN = "unassign"
    SUBMIT = "submit"
    APPROVE = "approve"
    RETURN = "return"
    CANCEL = "cancel"


class OrderAccess(models.TextChoices):
    LIMITED = "limited"
    FULL = "full"


class RequestKind(models.TextChoices):
    EXTRA_ORDER = "extra_order"
    CANCEL = "cancel"
    CHANGE = "change"
    RELEASE = "release"


class RequestStatus(models.TextChoices):
    PENDING = "pending"
    APPROVED = "approved"
    REJECTED = "rejected"
    WITHDRAWN = "withdrawn"
    EXPIRED = "expired"


ACTIVE_STATUS = OrderStatus.IN_PROGRESS

# Действия, после которых остальные pending-запросы переводятся в expired.
EXPIRING_ACTIONS = frozenset({
    OrderAction.TAKE,
    OrderAction.ASSIGN,
    OrderAction.UNASSIGN,
    OrderAction.APPROVE,
    OrderAction.CANCEL,
})
