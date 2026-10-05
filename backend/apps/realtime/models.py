from django.contrib.postgres.fields import ArrayField
from django.contrib.postgres.indexes import GinIndex
from django.db import models


class Event(models.Model):
    """Outbox realtime-событий (06-realtime, ADR-0016)."""

    organization = models.ForeignKey("accounts.Organization", on_delete=models.CASCADE, related_name="+")
    seq = models.BigIntegerField()
    type = models.CharField(max_length=48)
    to_all = models.BooleanField(default=False)
    to_admins = models.BooleanField(default=False)
    to_user_ids = ArrayField(models.BigIntegerField(), default=list, blank=True)
    data = models.JSONField()
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "realtime_event"
        constraints = [
            models.UniqueConstraint(fields=["organization", "seq"], name="event_org_seq_unique"),
        ]
        indexes = [GinIndex(fields=["to_user_ids"], name="event_to_user_ids_gin")]
