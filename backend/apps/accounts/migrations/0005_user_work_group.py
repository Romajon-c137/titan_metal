from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("accounts", "0004_staff_profile")]

    operations = [
        migrations.AddField(
            model_name="user",
            name="work_group",
            field=models.CharField(
                choices=[
                    ("primary", "Основные мастера"),
                    ("street", "Уличный мастер"),
                    ("workshop", "Мастера Цеха"),
                ],
                default="primary",
                max_length=16,
            ),
        ),
    ]
