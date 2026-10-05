from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("accounts", "0002_administration")]
    operations = [
        migrations.AddField(
            model_name="user",
            name="pbx_extension",
            field=models.CharField(blank=True, db_default="", default="", max_length=8),
        )
    ]
