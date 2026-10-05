from django.test import TestCase
from apps.accounts.models import Organization, User
from apps.contacts.models import Contact
from apps.districts.models import District
from apps.orders.models import Order, OrderTransition, OrderRequest, OrderAttachment
from apps.conversations.models import Conversation, Message, Attachment
from apps.whatsapp.models import WhatsAppInstance, InboundWebhook
from apps.realtime.models import Event
from database_action import execute

class ResetTests(TestCase):
 def setUp(self):
  self.org=Organization.objects.create(name="Test",slug="test")
  self.user=User.objects.create(organization=self.org,phone="+996700000002",full_name="Master")
  self.contact=Contact.objects.create(organization=self.org,display_name="Customer")
  self.district=District.objects.create(organization=self.org,name="District")
  self.instance=WhatsAppInstance.objects.create(organization=self.org,id_instance="test",api_url="https://invalid")
  self.chat=Conversation.objects.create(organization=self.org,instance=self.instance,contact=self.contact,wa_chat_id="996990373761@c.us")
  self.message=Message.objects.create(organization=self.org,conversation=self.chat,direction="in",text="Test")
  Attachment.objects.create(message=self.message)
  self.order=Order.objects.create(organization=self.org,number=1001,title="Test",district=self.district,contact=self.contact,created_by=self.user)
  req=OrderRequest.objects.create(organization=self.org,order=self.order,author=self.user,kind="return",comment="Test")
  OrderTransition.objects.create(organization=self.org,order=self.order,actor=self.user,request=req,action="create",to_status="new")
  OrderAttachment.objects.create(organization=self.org,order=self.order,created_by=self.user,file="orders/test.jpg")
  Event.objects.create(organization=self.org,seq=1,type="message.created",data={"message_id":self.message.id})
  InboundWebhook.objects.create(instance=self.instance,type_webhook="incomingMessageReceived",dedupe_key="test",payload={})
 def test_clear_removes_dependencies_preserves_company_contacts_staff(self):
  result=execute("clear",self.org.pk)
  self.assertEqual(result["after"]["chats"],0)
  self.assertEqual(result["after"]["orders"],0)
  for model in (Message,Attachment,OrderTransition,OrderRequest,OrderAttachment,Event,InboundWebhook):self.assertFalse(model.objects.exists())
  self.assertTrue(User.objects.filter(pk=self.user.pk).exists())
  self.assertTrue(Contact.objects.filter(pk=self.contact.pk).exists())
  self.assertTrue(District.objects.filter(pk=self.district.pk).exists())
  self.instance.refresh_from_db();self.assertFalse(self.instance.is_active)
  execute("resume",self.org.pk);self.instance.refresh_from_db();self.assertTrue(self.instance.is_active)
 def test_multiple_companies_refused_before_any_delete(self):
  Organization.objects.create(name="Other",slug="other")
  with self.assertRaises(RuntimeError):execute("clear",self.org.pk)
  self.assertTrue(Message.objects.exists())
 def test_status_never_deletes(self):
  self.assertEqual(execute("status",self.org.pk)["messages"],1)
  self.assertTrue(Order.objects.exists())

 def test_actual_manage_shell_entrypoint_runs_clear_and_emits_completion_marker(self):
  import io,os
  from pathlib import Path
  from contextlib import redirect_stdout
  from unittest.mock import patch
  from django.core.management import call_command
  output=io.StringIO()
  with patch.dict(os.environ,{"CONTROL_MODE":"clear","CONTROL_ORG_ID":str(self.org.pk)}),redirect_stdout(output):
   call_command("shell",command=Path("/control/database_action.py").read_text())
  self.assertIn("RESET_COMPLETE",output.getvalue())
  self.assertFalse(Order.objects.exists())
  self.assertFalse(Message.objects.exists())
