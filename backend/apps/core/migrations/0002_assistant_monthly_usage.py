from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("core", "0001_initial")]

    operations = [
        migrations.CreateModel(
            name="AssistantMonthlyUsage",
            fields=[
                ("month", models.DateField(primary_key=True, serialize=False)),
                ("spent", models.PositiveBigIntegerField(default=0)),
                ("reserved", models.PositiveBigIntegerField(default=0)),
                ("requests", models.PositiveIntegerField(default=0)),
            ],
        ),
    ]
