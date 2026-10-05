from django.db import migrations, models

class Migration(migrations.Migration):
    dependencies = [("orders", "0002_orderattachment")]
    operations = [migrations.AddField(model_name="order", name="final_amount", field=models.PositiveIntegerField(null=True, blank=True))]
