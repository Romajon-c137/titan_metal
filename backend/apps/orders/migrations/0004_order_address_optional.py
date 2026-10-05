from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("orders", "0003_order_final_amount")]
    operations = [
        migrations.AlterField(
            model_name="order",
            name="address",
            field=models.CharField(blank=True, default="", max_length=300),
        )
    ]
