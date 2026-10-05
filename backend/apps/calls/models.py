from django.db import models


class Call(models.Model):
    organization = models.ForeignKey(
        "accounts.Organization", on_delete=models.PROTECT, related_name="calls"
    )
    pbx_linkedid = models.CharField(max_length=64)
    started_at = models.DateTimeField()
    direction = models.CharField(
        max_length=12,
        choices=(("incoming", "Incoming"), ("outgoing", "Outgoing"), ("internal", "Internal")),
    )
    status = models.CharField(
        max_length=12,
        choices=(
            ("answered", "Answered"),
            ("missed", "Missed"),
            ("busy", "Busy"),
            ("failed", "Failed"),
        ),
    )
    source = models.CharField(max_length=80, blank=True)
    destination = models.CharField(max_length=80, blank=True)
    client_phone = models.CharField(max_length=15, blank=True)
    employee_extension = models.CharField(max_length=8, blank=True)
    employee = models.ForeignKey(
        "accounts.User", on_delete=models.SET_NULL, null=True, blank=True, related_name="pbx_calls"
    )
    contact = models.ForeignKey(
        "contacts.Contact", on_delete=models.SET_NULL, null=True, blank=True, related_name="calls"
    )
    duration = models.PositiveIntegerField(default=0)
    billsec = models.PositiveIntegerField(default=0)
    recording_relative_path = models.CharField(max_length=512, blank=True)
    synced_at = models.DateTimeField(auto_now=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "calls_call"
        constraints = [
            models.UniqueConstraint(
                fields=["organization", "pbx_linkedid"], name="call_org_linkedid_unique"
            )
        ]
        indexes = [
            models.Index(fields=["organization", "-started_at", "-id"], name="call_org_started_idx"),
            models.Index(fields=["organization", "direction", "-started_at"], name="call_org_direction_idx"),
            models.Index(fields=["organization", "employee", "-started_at"], name="call_org_employee_idx"),
        ]

