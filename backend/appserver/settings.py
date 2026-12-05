import os
import importlib
from pathlib import Path
from datetime import timedelta

BASE_DIR = Path(__file__).resolve().parent.parent
ENV_FILE = BASE_DIR / '.env'

try:
    from decouple import Config, RepositoryEnv

    if ENV_FILE.exists():
        _env_config = Config(RepositoryEnv(str(ENV_FILE)))

        def config(key, default='', cast=str):
            return _env_config(key, default=default, cast=cast)
    else:
        from decouple import config
except ImportError:
    def config(key, default='', cast=str):
        return cast(os.environ.get(key, default))

SECRET_KEY = config('SECRET_KEY', default='django-insecure-change-me')
DEBUG = config('DEBUG', default=False, cast=bool)
if not DEBUG and (SECRET_KEY == 'django-insecure-change-me' or len(SECRET_KEY) < 50):
    from django.core.exceptions import ImproperlyConfigured
    raise ImproperlyConfigured('Set a unique SECRET_KEY of at least 50 characters for this client.')
VISIT_GEOCODER_URL = config('VISIT_GEOCODER_URL', default='')
APP_NAME = "De'glora Cosmed"
COMPANY_NAME = "De'glora Cosmed"
ALLOWED_HOSTS = [
    host.strip() for host in config('ALLOWED_HOSTS', default='localhost,127.0.0.1').split(',') if host.strip()
]

INSTALLED_APPS = [
    'daphne',
    'django.contrib.admin',
    'django.contrib.auth',
    'django.contrib.contenttypes',
    'django.contrib.sessions',
    'django.contrib.messages',
    'django.contrib.staticfiles',
    # Third-party
    'rest_framework',
    'rest_framework_simplejwt',
    'rest_framework_simplejwt.token_blacklist',
    'corsheaders',
    'django_filters',
    'channels',
    # Local
    'core',
]

_whitenoise_middleware = (
    ['whitenoise.middleware.WhiteNoiseMiddleware'] if not DEBUG else []
)
MIDDLEWARE = [
    'django.middleware.security.SecurityMiddleware',
    'core.observability.RequestIDMiddleware',
    'django.middleware.gzip.GZipMiddleware',
    *_whitenoise_middleware,
    'django.contrib.sessions.middleware.SessionMiddleware',
    'corsheaders.middleware.CorsMiddleware',
    'django.middleware.common.CommonMiddleware',
    'django.middleware.csrf.CsrfViewMiddleware',
    'django.contrib.auth.middleware.AuthenticationMiddleware',
    'django.contrib.messages.middleware.MessageMiddleware',
    'django.middleware.clickjacking.XFrameOptionsMiddleware',
]

ROOT_URLCONF = 'appserver.urls'

TEMPLATES = [
    {
        'BACKEND': 'django.template.backends.django.DjangoTemplates',
        'DIRS': [],
        'APP_DIRS': True,
        'OPTIONS': {
            'context_processors': [
                'django.template.context_processors.debug',
                'django.template.context_processors.request',
                'django.contrib.auth.context_processors.auth',
                'django.contrib.messages.context_processors.messages',
            ],
        },
    },
]

WSGI_APPLICATION = 'appserver.wsgi.application'
ASGI_APPLICATION = 'appserver.asgi.application'

# Django Channels – use Redis if REDIS_URL is set, otherwise in-memory (single worker)
_redis_url = config('REDIS_URL', default='')

if _redis_url:
    CHANNEL_LAYERS = {
        'default': {
            'BACKEND': 'channels_redis.core.RedisChannelLayer',
            'CONFIG': {
                'hosts': [_redis_url],
            },
        },
    }
else:
    CHANNEL_LAYERS = {
        'default': {
            'BACKEND': 'channels.layers.InMemoryChannelLayer',
        },
    }


_db_engine = config('DB_ENGINE', default='django.db.backends.mysql').strip()
if _db_engine not in ('mysql', 'django.db.backends.mysql'):
    from django.core.exceptions import ImproperlyConfigured
    raise ImproperlyConfigured('Production uses MySQL. Set DB_ENGINE=django.db.backends.mysql.')
_db_engine = 'django.db.backends.mysql'

if _db_engine == 'django.db.backends.mysql':
    try:
        if importlib.util.find_spec('pymysql') is not None:
            pymysql = importlib.import_module('pymysql')
            pymysql.install_as_MySQLdb()
    except Exception:
        pass

DATABASES = {
    'default': {
        'ENGINE': _db_engine,
        'NAME': config('DB_NAME', default='fieldwork'),
        'USER': config('DB_USER', default=''),
        'PASSWORD': config('DB_PASSWORD', default=''),
        'HOST': config('DB_HOST', default='localhost'),
        'PORT': config('DB_PORT', default='3306'),
        'CONN_MAX_AGE': 60,
        'OPTIONS': {
            'charset': 'utf8mb4',
            'init_command': "SET sql_mode='STRICT_TRANS_TABLES'",
        },
    }
}



AUTH_USER_MODEL = 'core.User'

AUTH_PASSWORD_VALIDATORS = [
    {'NAME': 'django.contrib.auth.password_validation.UserAttributeSimilarityValidator'},
    {'NAME': 'django.contrib.auth.password_validation.MinimumLengthValidator'},
    {'NAME': 'django.contrib.auth.password_validation.CommonPasswordValidator'},
    {'NAME': 'django.contrib.auth.password_validation.NumericPasswordValidator'},
]

LANGUAGE_CODE = 'en-us'
TIME_ZONE = 'Asia/Kolkata'
USE_I18N = True
USE_TZ = True

STATIC_URL = 'static/'
STATIC_ROOT = BASE_DIR / 'staticfiles'
if not DEBUG:
    STATICFILES_STORAGE = 'whitenoise.storage.CompressedManifestStaticFilesStorage'

MEDIA_URL = 'media/'
MEDIA_ROOT = BASE_DIR / 'media'

DEFAULT_AUTO_FIELD = 'django.db.models.BigAutoField'

# REST Framework
REST_FRAMEWORK = {
    'DEFAULT_AUTHENTICATION_CLASSES': (
        'rest_framework_simplejwt.authentication.JWTAuthentication',
    ),
    'DEFAULT_PERMISSION_CLASSES': (
        'rest_framework.permissions.IsAuthenticated',
    ),
    'DEFAULT_FILTER_BACKENDS': (
        'django_filters.rest_framework.DjangoFilterBackend',
        'rest_framework.filters.SearchFilter',
        'rest_framework.filters.OrderingFilter',
    ),
    'DEFAULT_PAGINATION_CLASS': 'core.pagination.UnlimitedPageNumberPagination',
    'PAGE_SIZE': 10000,
    'DEFAULT_THROTTLE_CLASSES': (
        'rest_framework.throttling.AnonRateThrottle',
        'rest_framework.throttling.UserRateThrottle',
    ),
    'DEFAULT_THROTTLE_RATES': {
        'anon': '120/hour',
        'user': '1200/hour',
        'login': '20/minute',
        'export': '60/hour',
    },
}

# JWT Settings
# Token lifetimes can be configured for this application.
_jwt_access_minutes = max(config('JWT_ACCESS_MINUTES', default=30, cast=int), 5)
_jwt_refresh_days = max(config('JWT_REFRESH_DAYS', default=30, cast=int), 1)

SIMPLE_JWT = {
    'ACCESS_TOKEN_LIFETIME': timedelta(minutes=_jwt_access_minutes),
    'REFRESH_TOKEN_LIFETIME': timedelta(days=_jwt_refresh_days),
    'ROTATE_REFRESH_TOKENS': True,
    'BLACKLIST_AFTER_ROTATION': True,
    'AUTH_HEADER_TYPES': ('Bearer',),
}

# CORS — only allow localhost dev origins when DEBUG is enabled.
CORS_ALLOW_ALL_ORIGINS = DEBUG
_prod_origins = [o.strip() for o in config('CORS_ORIGINS', default='').split(',') if o.strip()]
_legacy_prod_origin = config('CORS_ORIGIN', default='').strip()
if _legacy_prod_origin:
    _prod_origins.append(_legacy_prod_origin)

_dev_origins = [
    'http://localhost:3000',
    'http://localhost:8081',
    'http://localhost:19006',
    'http://localhost:19000',
    'http://10.0.2.2:8000',
] if DEBUG else []

CORS_ALLOWED_ORIGINS = list(dict.fromkeys([*_dev_origins, *_prod_origins]))
CSRF_TRUSTED_ORIGINS = [
    o.strip() for o in config('CSRF_TRUSTED_ORIGINS', default='').split(',') if o.strip()
]
CORS_ALLOW_HEADERS = [
    'accept',
    'accept-encoding',
    'authorization',
    'content-type',
    'dnt',
    'origin',
    'user-agent',
    'x-csrftoken',
    'x-requested-with',
]

# File upload limits
DATA_UPLOAD_MAX_MEMORY_SIZE = 10 * 1024 * 1024  # 10 MB
FILE_UPLOAD_MAX_MEMORY_SIZE = 10 * 1024 * 1024  # 10 MB

# ─── SMS Gateway ──────────────────────────────────────────────────────────────
# Set SMS_BACKEND to 'msg91' or 'fast2sms' to send real SMS.
# Leave as 'console' (default) during development.
SMS_BACKEND = config('SMS_BACKEND', default='console')  # 'console' | 'msg91' | 'fast2sms'

# MSG91 (https://msg91.com) — get free credits after signup
MSG91_AUTHKEY  = config('MSG91_AUTHKEY', default='')
MSG91_SENDER   = config('MSG91_SENDER', default='')   # Client-specific approved sender ID
MSG91_TEMPLATE_ID = config('MSG91_TEMPLATE_ID', default='')  # DLT template ID (required in India)

# Fast2SMS (https://www.fast2sms.com) — easiest free tier in India
FAST2SMS_APIKEY = config('FAST2SMS_APIKEY', default='')

# ─── Security (production) ───────────────────────────────────────────────────
if not DEBUG:
    SECURE_PROXY_SSL_HEADER = ('HTTP_X_FORWARDED_PROTO', 'https')
    SECURE_SSL_REDIRECT = True
    SECURE_REDIRECT_EXEMPT = [r'^api/health/?$']
    SESSION_COOKIE_SECURE = True
    CSRF_COOKIE_SECURE = True
    SECURE_HSTS_SECONDS = 31536000
    SECURE_HSTS_INCLUDE_SUBDOMAINS = False
    SECURE_HSTS_PRELOAD = False
    SECURE_CONTENT_TYPE_NOSNIFF = True

# ─── Logging ─────────────────────────────────────────────────
# Suppress the harmless "Broken pipe" warnings that Django's dev server emits
# when a client (mobile app / browser) closes a connection before the server
# finishes writing the response (common with simultaneous parallel API calls).
LOGGING = {
    'version': 1,
    'disable_existing_loggers': False,
    'formatters': {
        'json': {
            '()': 'core.observability.JsonLogFormatter',
        },
        'simple': {
            'format': '%(asctime)s %(levelname)s [%(request_id)s] %(name)s: %(message)s',
        },
    },
    'filters': {
        'suppress_broken_pipe': {
            '()': 'django.utils.log.CallbackFilter',
            'callback': lambda record: 'Broken pipe' not in record.getMessage(),
        },
        'request_id': {
            '()': 'core.observability.RequestIDLogFilter',
        },
    },
    'handlers': {
        'console': {
            'class': 'logging.StreamHandler',
            'formatter': 'json' if not DEBUG else 'simple',
            'filters': ['suppress_broken_pipe', 'request_id'],
        },
    },
    'root': {
        'handlers': ['console'],
        'level': 'INFO',
    },
    'loggers': {
        'django.server': {
            'handlers': ['console'],
            'level': 'INFO',
            'propagate': False,
            'filters': ['suppress_broken_pipe', 'request_id'],
        },
    },
}

CACHES = {
    "default": {
        "BACKEND": "django.core.cache.backends.locmem.LocMemCache",
        "LOCATION": "unique-snowflake",
    }
}
