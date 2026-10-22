from django.db import models

from apps.core.models import TimestampedModel


class Contact(TimestampedModel):
    organization = models.ForeignKey(
        "accounts.Organization", on_delete=models.PROTECT, related_name="contacts"
    )
    display_name = models.CharField(max_length=120)
    avatar_url = models.TextField(blank=True, default="")
    note = models.TextField(blank=True)
    created_by = models.ForeignKey(
        "accounts.User", on_delete=models.SET_NULL, null=True, blank=True, related_name="+"
    )

    class Meta:
        db_table = "contacts_contact"
        indexes = [models.Index(fields=["organization"], name="contact_org_idx")]

    def __str__(self) -> str:  # pragma: no cover
        return self.display_name


class ContactPhone(models.Model):
    organization = models.ForeignKey(
        "accounts.Organization", on_delete=models.CASCADE, related_name="contact_phones"
    )
    contact = models.ForeignKey(Contact, on_delete=models.CASCADE, related_name="phones")
    e164 = models.CharField(max_length=20)
    is_primary = models.BooleanField(default=True)
    wa_chat_id = models.CharField(max_length=64, blank=True, null=True)

    class Meta:
        db_table = "contacts_contact_phone"
        constraints = [
            models.UniqueConstraint(
                fields=["organization", "e164"], name="contact_phone_org_e164_unique"
            ),
            models.UniqueConstraint(
                fields=["contact"],
                condition=models.Q(is_primary=True),
                name="one_primary_phone_per_contact",
            ),
        ]
