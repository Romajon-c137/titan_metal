from apps.accounts.models import Organization,User
from apps.whatsapp.models import WhatsAppInstance
print({"organizations":list(Organization.objects.values_list("id",flat=True)), "owner_org":User.objects.get(phone="+996990373761").organization_id,"instances":list(WhatsAppInstance.objects.values("id","organization_id","is_active"))})
