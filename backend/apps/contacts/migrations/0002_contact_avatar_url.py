from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("contacts", "0001_initial")]

    operations = [
        migrations.AddField(
            model_name="contact",
            name="avatar_url",
            field=models.TextField(blank=True, default=""),
        ),
    ]
