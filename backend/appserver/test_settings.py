"""Isolated test configuration: never reads deployment credentials or databases."""
import os
SECRET_KEY = 'fieldwork-isolated-tests-only'
COMPANY_NAME = 'Example Company'
APP_NAME = 'Example Fieldwork'
INSTALLED_APPS = [
    'django.contrib.auth', 'django.contrib.contenttypes', 'django.contrib.sessions',
    'rest_framework', 'rest_framework_simplejwt.token_blacklist', 'django_filters', 'core',
]
DATABASES = {'default': {'ENGINE': 'django.db.backends.sqlite3', 'NAME': ':memory:'}}
AUTH_USER_MODEL = 'core.User'
USE_TZ = True
TIME_ZONE = 'Asia/Kolkata'
DEFAULT_AUTO_FIELD = 'django.db.models.BigAutoField'
ROOT_URLCONF = 'appserver.test_urls'
ALLOWED_HOSTS = ['testserver', 'localhost']
MIDDLEWARE = []
PASSWORD_HASHERS = ['django.contrib.auth.hashers.MD5PasswordHasher']
CACHES = {'default': {'BACKEND': 'django.core.cache.backends.locmem.LocMemCache'}}
CHANNEL_LAYERS = {}
REST_FRAMEWORK = {
    'DEFAULT_AUTHENTICATION_CLASSES': ['rest_framework.authentication.SessionAuthentication'],
    'DEFAULT_PERMISSION_CLASSES': ['rest_framework.permissions.IsAuthenticated'],
    'DEFAULT_PAGINATION_CLASS': 'core.pagination.UnlimitedPageNumberPagination',
    'PAGE_SIZE': 10000,
    'DEFAULT_THROTTLE_RATES': {
        'anon': '10000/hour',
        'user': '10000/hour',
        'login': '1000/minute',
        'export': '1000/hour',
    },
}
MEDIA_URL = '/media/'
MEDIA_ROOT = 'test-media'
