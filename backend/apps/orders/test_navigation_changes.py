from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient
from apps.accounts.models import Organization, User
from apps.contacts.models import Contact
from apps.districts.models import District
from apps.core.errors import Conflict, Forbidden
from . import services, policy
from .models import Order

@override_settings(ALLOWED_HOSTS=['testserver'])
class NavigationOrderChangesTests(TestCase):
    def setUp(self):
        self.org = Organization.objects.create(name='Test', slug='nav-orders')
        self.admin = User.objects.create(organization=self.org,phone='+996700000071',role='admin')
        self.employee = User.objects.create(organization=self.org,phone='+996700000072',role='employee')
        self.contact = Contact.objects.create(organization=self.org,display_name='Client')
        self.district = District.objects.create(organization=self.org,name='District')
        self.order = Order.objects.create(organization=self.org,number=1,title='Finished',contact=self.contact,
            district=self.district,created_by=self.admin,assignee=self.employee,status='completed',
            final_amount=12000,completed_at=timezone.now(),submitted_at=timezone.now(),total_amount=10000)
        self.client = APIClient()
        self.client.force_authenticate(self.admin)

    def test_completed_returns_only_to_review_and_can_be_edited_and_approved_again(self):
        old_assignee = self.order.assignee_id
        old_submission = self.order.submitted_at
        result = services.return_order(actor=self.admin,order_id=self.order.id,reason='Correction',to_pool=True)
        self.assertEqual(result.status,'review')
        self.assertEqual(result.assignee_id,old_assignee)
        self.assertEqual(result.submitted_at,old_submission)
        self.assertIsNone(result.completed_at)
        self.assertIsNone(result.final_amount)
        self.assertEqual(result.version,2)
        self.assertTrue(policy.can(self.admin,'edit',result))
        result = services.edit_order(actor=self.admin,order_id=result.id,version=2,description='Corrected')
        self.assertEqual(result.status,'review')
        with self.assertRaises(Conflict):
            services.edit_order(actor=self.admin,order_id=result.id,version=2,title='Stale')
        result = services.approve_order(actor=self.admin,order_id=result.id,final_amount=11000)
        self.assertEqual(result.status,'completed')
        self.assertEqual(result.final_amount,11000)
        self.assertIsNotNone(result.completed_at)
        self.assertEqual(self.order.transitions.filter(action='return',to_status='review').count(),1)

    def test_employee_cannot_reopen_completed_order(self):
        with self.assertRaises(Forbidden):
            services.return_order(actor=self.employee,order_id=self.order.id,reason='Correction',to_pool=False)
        self.order.refresh_from_db()
        self.assertEqual(self.order.status,'completed')

    def test_http_exposes_return_action_then_edit_on_review(self):
        details=self.client.get(f'/api/v1/orders/{self.order.id}',secure=True)
        self.assertIn('return',details.data['allowed_actions'])
        result=self.client.post(f'/api/v1/orders/{self.order.id}/return',{'reason':'Correction','to_pool':False},format='json',secure=True,HTTP_IDEMPOTENCY_KEY='4c8d3b1a-f258-4faa-9ccc-d4bc540c9ffd')
        self.assertEqual(result.status_code,200,result.data)
        self.assertEqual(result.data['status'],'review')
        self.assertIn('edit',result.data['allowed_actions'])

    def test_contact_filter_all_statuses_and_pagination_without_other_contacts(self):
        other=Contact.objects.create(organization=self.org,display_name='Other')
        for n in range(2,29):
            Order.objects.create(organization=self.org,number=n,title=f'Order {n}',contact=self.contact if n<28 else other,
                district=self.district,created_by=self.admin,status='new' if n%2 else 'cancelled')
        url=f'/api/v1/orders?contact_id={self.contact.id}&limit=5'
        found=[]
        while url:
            response=self.client.get(url,secure=True)
            self.assertEqual(response.status_code,200,response.data)
            found.extend(item['id'] for item in response.data['results'])
            cursor=response.data['next_cursor']
            from urllib.parse import urlencode
            url='/api/v1/orders?'+urlencode({'contact_id':self.contact.id,'limit':5,'cursor':cursor}) if cursor else None
        self.assertEqual(len(found),27)
        self.assertEqual(len(set(found)),27)
        self.assertIn(self.order.id,found)

    def test_contact_filter_validates_and_does_not_cross_organizations(self):
        foreign=Organization.objects.create(name='Other',slug='nav-other')
        contact=Contact.objects.create(organization=foreign,display_name='Private')
        response=self.client.get(f'/api/v1/orders?contact_id={contact.id}',secure=True)
        self.assertEqual(response.status_code,200)
        self.assertEqual(response.data['results'],[])
        for invalid in ['0','abc','-1']:
            response=self.client.get('/api/v1/orders',{'contact_id':invalid},secure=True)
            self.assertEqual(response.status_code,422,response.data)

    def test_chat_status_uses_latest_created_order_and_no_per_chat_queries(self):
        from apps.whatsapp.models import WhatsAppInstance
        from apps.conversations.models import Conversation
        from apps.conversations.selectors import conversation_list
        from apps.conversations.serializers import ConversationSerializer
        instance=WhatsAppInstance.objects.create(organization=self.org,id_instance='status-test',api_url='https://example.invalid')
        conversation=Conversation.objects.create(organization=self.org,instance=instance,wa_chat_id='test@c.us',contact=self.contact)
        latest=Order.objects.create(organization=self.org,number=2,title='Latest',contact=self.contact,
            district=self.district,created_by=self.admin,status='new')
        Order.objects.filter(pk=self.order.pk).update(updated_at=timezone.now())
        for status in ['new','in_progress','completed','review','cancelled']:
            Order.objects.filter(pk=latest.pk).update(status=status, assignee=self.employee if status in ['in_progress','review','completed'] else None)
            with self.assertNumQueries(1):
                data=ConversationSerializer(conversation_list(self.admin),many=True).data
                self.assertEqual(data[0]['latest_order_status'],status)
        other=Contact.objects.create(organization=self.org,display_name='No orders')
        Conversation.objects.create(organization=self.org,instance=instance,wa_chat_id='none@c.us',contact=other)
        with self.assertNumQueries(1):
            data=ConversationSerializer(conversation_list(self.admin),many=True).data
            self.assertIsNone(next(c for c in data if c['contact_id']==other.id)['latest_order_status'])

    def test_employee_chat_status_does_not_expose_another_employee_order(self):
        from apps.whatsapp.models import WhatsAppInstance
        from apps.conversations.models import Conversation
        from apps.conversations.selectors import conversation_list
        from apps.conversations.serializers import ConversationSerializer
        instance=WhatsAppInstance.objects.create(organization=self.org,id_instance='private-status',api_url='https://example.invalid')
        Conversation.objects.create(organization=self.org,instance=instance,wa_chat_id='private@c.us',contact=self.contact)
        Order.objects.filter(pk=self.order.pk).update(status='in_progress')
        Order.objects.create(organization=self.org,number=2,title='Other master',contact=self.contact,
            district=self.district,created_by=self.admin,assignee=self.admin,status='completed')
        data=ConversationSerializer(conversation_list(self.employee),many=True).data
        self.assertEqual(len(data),1)
        self.assertEqual(data[0]['latest_order_status'],'in_progress')
