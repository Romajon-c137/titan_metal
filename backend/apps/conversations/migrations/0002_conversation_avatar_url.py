from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("conversations", "0001_initial")]

    operations = [
        migrations.AddField(
            model_name="conversation",
            name="avatar_url",
            field=models.TextField(blank=True, default=""),
        ),
    ]
