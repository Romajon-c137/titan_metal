from django.db import models
from django.db.models.functions import Lower


class District(models.Model):
    organization = models.ForeignKey("accounts.Organization", on_delete=models.CASCADE, related_name="districts")
    name = models.CharField(max_length=80)
    sort_order = models.IntegerField(default=0)
    is_active = models.BooleanField(default=True)

    class Meta:
        db_table = "districts_district"
        constraints = [
            models.UniqueConstraint(
                Lower("name"), "organization", name="district_name_unique_ci"
            ),
        ]
        indexes = [models.Index(fields=["organization", "is_active"], name="district_org_active_idx")]

    def __str__(self) -> str:  # pragma: no cover
        return self.name
