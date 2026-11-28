from datetime import timedelta

from django.db import migrations
from django.db.models import F


def correct_existing_calls(apps, schema_editor):
    Call = apps.get_model("calls", "Call")
    Call.objects.update(started_at=F("started_at") - timedelta(hours=6))


def reverse_correction(apps, schema_editor):
    Call = apps.get_model("calls", "Call")
    Call.objects.update(started_at=F("started_at") + timedelta(hours=6))


class Migration(migrations.Migration):
    dependencies = [("calls", "0001_initial")]

    operations = [migrations.RunPython(correct_existing_calls, reverse_correction)]
