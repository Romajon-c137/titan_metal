from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("whatsapp", "0001_initial")]

    operations = [
        migrations.AddField(
            model_name="whatsappinstance",
            name="provider",
            field=models.CharField(
                choices=[("green_api", "Green API"), ("wazzup", "Wazzup")],
                default="green_api",
                max_length=16,
            ),
        ),
        migrations.AddField(
            model_name="whatsappinstance",
            name="wazzup_channel_id",
            field=models.UUIDField(blank=True, null=True, unique=True),
        ),
    ]
