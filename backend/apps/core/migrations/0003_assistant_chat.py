from django.conf import settings
from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [
        ("core", "0002_assistant_monthly_usage"),
        migrations.swappable_dependency(settings.AUTH_USER_MODEL),
    ]

    operations = [
        migrations.CreateModel(
            name="AssistantChat",
            fields=[
                ("user", models.OneToOneField(
                    on_delete=django.db.models.deletion.CASCADE,
                    primary_key=True, serialize=False, to=settings.AUTH_USER_MODEL,
                )),
                ("revision", models.PositiveBigIntegerField(default=0)),
                ("messages", models.JSONField(default=list)),
            ],
        ),
    ]
