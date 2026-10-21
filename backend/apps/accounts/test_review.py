import uuid
from datetime import timedelta
from unittest.mock import patch
from django.core.cache import cache
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient
from apps.core.errors import Gone, ValidationFailed
from .models import Organization, User, Device, OtpChallenge
from .otp import hash_code
from .services import verify_otp, request_otp, set_password_from_token, _pst_key, login


@override_settings(ALLOWED_HOSTS=['testserver'], DEMO_TRUST_ALL_DEVICES=False)
class AuthReviewTests(TestCase):
    def setUp(self):
        cache.clear()
        self.org = Organization.objects.create(name='Review', slug='review')
        self.user = User.objects.create_user(phone='+996700000099', password='InitialPass!2026', organization=self.org)
        self.device = {'device_id': str(uuid.uuid4()), 'platform': 'android'}
        Device.objects.create(user=self.user, **self.device)

    def test_bad_otp_attempts_persist_and_fifth_consumes(self):
        ch = OtpChallenge.objects.create(user=self.user, phone=self.user.phone, purpose='login', device_id=self.device['device_id'], expires_at=timezone.now()+timedelta(minutes=5))
        ch.code_hash = hash_code(str(ch.pk), '123456')
        ch.save()
        for expected in range(1, 6):
            with self.assertRaises(Gone if expected == 5 else ValidationFailed):
                verify_otp(challenge_id=str(ch.pk), code='000000')
            ch.refresh_from_db()
            self.assertEqual(ch.attempts, expected)
        with self.assertRaises(Gone):
            verify_otp(challenge_id=str(ch.pk), code='123456')

    def test_new_device_reset_weak_then_valid_password(self):
        device = {'device_id': str(uuid.uuid4()), 'platform': 'ios'}
        with patch('apps.accounts.services.get_backend') as delivery:
            delivery.return_value.send.return_value = 'sent'
            with patch('apps.accounts.services.generate_code', return_value='123456'):
                challenge = request_otp(phone=self.user.phone, purpose='reset_password', device=device)
        token = verify_otp(challenge_id=challenge['challenge_id'], code='123456')['password_setup_token']
        with self.assertRaises(ValidationFailed):
            set_password_from_token(token=token, password='123')
        self.assertIsNotNone(cache.get(_pst_key(token)))
        client = APIClient()
        with self.captureOnCommitCallbacks(execute=True):
            response = client.post('/api/v1/auth/password/set', {'password_setup_token': token, 'password': 'ChangedPass!2026'}, format='json', secure=True)
        self.assertEqual(response.status_code, 200, response.data)
        self.user.refresh_from_db()
        self.assertTrue(self.user.check_password('ChangedPass!2026'))
        self.assertEqual(self.user.token_version, 1)
        self.assertIsNone(cache.get(_pst_key(token)))
        self.assertTrue(Device.objects.get(user=self.user, device_id=device['device_id']).is_trusted)

    def test_revoked_device_requires_otp(self):
        Device.objects.filter(user=self.user).update(verified_at=timezone.now(), revoked_at=timezone.now())
        with patch('apps.accounts.services.get_backend') as delivery:
            delivery.return_value.send.return_value = 'sent'
            result = login(phone=self.user.phone, password='InitialPass!2026', device=self.device)
        self.assertIn('challenge', result)

    def test_expired_bearer_does_not_block_public_login(self):
        client = APIClient()
        client.credentials(HTTP_AUTHORIZATION='Bearer invalid')
        with patch('apps.accounts.views.services.login', return_value={'challenge': {'challenge_id': str(uuid.uuid4())}}):
            response = client.post('/api/v1/auth/login', {'phone': self.user.phone, 'password': 'InitialPass!2026', 'device': self.device}, format='json', secure=True)
        self.assertEqual(response.status_code, 202, response.data)

    def test_password_setup_token_dies_when_sessions_are_revoked(self):
        cache.set(_pst_key('test-token'), {'user_id': self.user.pk,
            'device_id': self.device['device_id'], 'token_version': self.user.token_version}, 600)
        self.user.bump_token_version()
        with self.assertRaises(Gone):
            set_password_from_token(token='test-token', password='ChangedPass!2026')
        self.user.refresh_from_db()
        self.assertTrue(self.user.check_password('InitialPass!2026'))
