from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("accounts", "0003_user_pbx_extension")]
    operations = [
        migrations.AddField(model_name="user", name="age", field=models.PositiveSmallIntegerField(blank=True, null=True)),
        migrations.AddField(model_name="user", name="experience_years", field=models.PositiveSmallIntegerField(blank=True, null=True)),
        migrations.AddField(model_name="user", name="photo", field=models.TextField(blank=True, default="", db_default="")),
    ]
