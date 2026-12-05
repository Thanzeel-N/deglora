"""Independent local development backend. Never use for public hosting."""
import os
import secrets
from pathlib import Path

_local_root = Path(__file__).resolve().parent.parent / '.local'
_local_root.mkdir(exist_ok=True)
_key_file = _local_root / 'secret.key'
if not _key_file.exists():
    _key_file.write_text(secrets.token_urlsafe(64), encoding='utf-8')
os.environ['SECRET_KEY'] = _key_file.read_text(encoding='utf-8').strip()
os.environ['DEBUG'] = 'True'

from .settings import *  # noqa: E402,F403

DEBUG = True
ALLOWED_HOSTS = ['localhost', '127.0.0.1', '[::1]']
DATABASES = {'default': {'ENGINE': 'django.db.backends.sqlite3',
                         'NAME': _local_root / 'fieldwork.sqlite3'}}
MEDIA_ROOT = _local_root / 'media'
MEDIA_URL = '/media/'
CHANNEL_LAYERS = {'default': {'BACKEND': 'channels.layers.InMemoryChannelLayer'}}
EMAIL_BACKEND = 'django.core.mail.backends.console.EmailBackend'
SMS_BACKEND = 'console'
SECURE_SSL_REDIRECT = False
SESSION_COOKIE_SECURE = False
CSRF_COOKIE_SECURE = False
