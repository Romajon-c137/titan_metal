import django.db.models.deletion
from django.db import migrations, models


class Migration(migrations.Migration):
    initial = True
    dependencies = [("accounts", "0003_user_pbx_extension"), ("contacts", "0001_initial")]
    operations = [
        migrations.CreateModel(
            name="Call",
            fields=[
                ("id", models.BigAutoField(auto_created=True, primary_key=True, serialize=False, verbose_name="ID")),
                ("pbx_linkedid", models.CharField(max_length=64)),
                ("started_at", models.DateTimeField()),
                ("direction", models.CharField(choices=[("incoming", "Incoming"), ("outgoing", "Outgoing"), ("internal", "Internal")], max_length=12)),
                ("status", models.CharField(choices=[("answered", "Answered"), ("missed", "Missed"), ("busy", "Busy"), ("failed", "Failed")], max_length=12)),
                ("source", models.CharField(blank=True, max_length=80)),
                ("destination", models.CharField(blank=True, max_length=80)),
                ("client_phone", models.CharField(blank=True, max_length=15)),
                ("employee_extension", models.CharField(blank=True, max_length=8)),
                ("duration", models.PositiveIntegerField(default=0)),
                ("billsec", models.PositiveIntegerField(default=0)),
                ("recording_relative_path", models.CharField(blank=True, max_length=512)),
                ("synced_at", models.DateTimeField(auto_now=True)),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("contact", models.ForeignKey(blank=True, null=True, on_delete=django.db.models.deletion.SET_NULL, related_name="calls", to="contacts.contact")),
                ("employee", models.ForeignKey(blank=True, null=True, on_delete=django.db.models.deletion.SET_NULL, related_name="pbx_calls", to="accounts.user")),
                ("organization", models.ForeignKey(on_delete=django.db.models.deletion.PROTECT, related_name="calls", to="accounts.organization")),
            ],
            options={"db_table": "calls_call"},
        ),
        migrations.AddConstraint(model_name="call", constraint=models.UniqueConstraint(fields=("organization", "pbx_linkedid"), name="call_org_linkedid_unique")),
        migrations.AddIndex(model_name="call", index=models.Index(fields=["organization", "-started_at", "-id"], name="call_org_started_idx")),
        migrations.AddIndex(model_name="call", index=models.Index(fields=["organization", "direction", "-started_at"], name="call_org_direction_idx")),
        migrations.AddIndex(model_name="call", index=models.Index(fields=["organization", "employee", "-started_at"], name="call_org_employee_idx")),
    ]

