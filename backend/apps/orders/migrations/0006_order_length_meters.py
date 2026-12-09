from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("orders", "0005_order_work_group")]

    operations = [
        migrations.AddField(
            model_name="order",
            name="length_meters",
            field=models.DecimalField(blank=True, decimal_places=2, max_digits=10, null=True),
        ),
    ]
