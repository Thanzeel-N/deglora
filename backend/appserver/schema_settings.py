"""Local fresh-database verification only; never reads production credentials."""
from .test_settings import *  # noqa: F403
from pathlib import Path

DATABASES = {'default': {'ENGINE': 'django.db.backends.sqlite3',
                         'NAME': Path(__file__).resolve().parent.parent / 'template-check.sqlite3'}}
