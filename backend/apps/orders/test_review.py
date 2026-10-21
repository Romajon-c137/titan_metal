from types import SimpleNamespace
from tempfile import TemporaryDirectory
from django.test import TestCase, override_settings, RequestFactory
from django.core.files.uploadedfile import SimpleUploadedFile
from django.core.exceptions import PermissionDenied
from django.core import signing
from apps.accounts.models import Organization, User
from apps.contacts.models import Contact
from apps.districts.models import District
from apps.core.views import media_without_chats
from .models import Order
from .models_attachments import OrderAttachment
from .attachments import AttachmentSerializer

class OrderMediaReviewTests(TestCase):
    def test_photo_requires_ticket_and_current_order_access(self):
        org = Organization.objects.create(name='Media', slug='media')
        admin = User.objects.create(organization=org, phone='+996700000001', role='admin')
        employee = User.objects.create(organization=org, phone='+996700000002')
        order = Order.objects.create(organization=org, number=1, title='Test', created_by=admin, district=District.objects.create(organization=org, name='D'), contact=Contact.objects.create(organization=org, display_name='C'))
        factory = RequestFactory()
        with TemporaryDirectory() as root, override_settings(MEDIA_ROOT=root):
            att = OrderAttachment.objects.create(organization=org, order=order, created_by=admin, file=SimpleUploadedFile('test.jpg', b'photo'), kind='photo')
            path = att.file.name
            with self.assertRaises(PermissionDenied):
                media_without_chats(factory.get('/media/'+path), path, root)
            url = AttachmentSerializer(att, context={'request': SimpleNamespace(user=admin)}).data['url']
            response = media_without_chats(factory.get(url), path, root)
            self.assertEqual(response.status_code, 200)
            response.file_to_stream.close()
            ticket = signing.dumps({'attachment_id': att.pk, 'user_id': employee.pk, 'token_version': 0}, salt='order-media')
            with self.assertRaises(PermissionDenied):
                media_without_chats(factory.get('/media/'+path, {'token':ticket}), path, root)
            order.assignee = employee
            order.status = 'in_progress'
            order.save()
            response = media_without_chats(factory.get('/media/'+path, {'token':ticket}), path, root)
            response.file_to_stream.close()
            employee.bump_token_version()
            with self.assertRaises(PermissionDenied):
                media_without_chats(factory.get('/media/'+path, {'token':ticket}), path, root)

    def test_employee_cannot_delete_submitted_report(self):
        from rest_framework.test import APIClient
        org = Organization.objects.create(name='Report', slug='report-delete')
        admin = User.objects.create(organization=org, phone='+996700000001', role='admin')
        employee = User.objects.create(organization=org, phone='+996700000002')
        order = Order.objects.create(organization=org, number=1, title='Test', created_by=admin, assignee=employee, status='review', district=District.objects.create(organization=org, name='D'), contact=Contact.objects.create(organization=org, display_name='C'))
        att = OrderAttachment.objects.create(organization=org, order=order, created_by=employee, file='orders/test/report.jpg', kind='report')
        client = APIClient()
        client.force_authenticate(employee)
        with override_settings(ALLOWED_HOSTS=['testserver']):
            result = client.delete(f'/api/v1/orders/{order.pk}/attachments/{att.pk}', secure=True)
        self.assertEqual(result.status_code, 403)
        self.assertTrue(OrderAttachment.objects.filter(pk=att.pk).exists())
