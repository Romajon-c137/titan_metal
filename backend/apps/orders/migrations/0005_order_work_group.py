from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("orders", "0004_order_address_optional")]

    operations = [
        migrations.AddField(
            model_name="order",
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
