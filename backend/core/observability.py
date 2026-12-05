"""Structured JSON logging, request ID correlation, and standardized HTTP error responses."""
from contextvars import ContextVar
from datetime import datetime, timezone
import json
import logging
import re
import uuid

from django.http import JsonResponse

_REQUEST_ID_CTX = ContextVar('request_id', default='-')
_SAFE_REQUEST_ID_RE = re.compile(r'^[A-Za-z0-9._-]{1,64}$')


def current_request_id():
    return _REQUEST_ID_CTX.get()


class RequestIDMiddleware:
    """Attach a per-request correlation ID for structured logs and response headers."""

    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        incoming = request.META.get('HTTP_X_REQUEST_ID', '').strip()
        req_id = incoming if _SAFE_REQUEST_ID_RE.match(incoming) else uuid.uuid4().hex[:12]
        request.request_id = req_id
        token = _REQUEST_ID_CTX.set(req_id)
        try:
            response = self.get_response(request)
        finally:
            _REQUEST_ID_CTX.reset(token)
        response['X-Request-ID'] = req_id
        return response


class RequestIDLogFilter(logging.Filter):
    """Inject the current correlation ID onto every emitted LogRecord."""

    def filter(self, record):
        record.request_id = current_request_id()
        return True


class JsonLogFormatter(logging.Formatter):
    """Emit structured single-line JSON logs safe for log aggregation."""

    def format(self, record):
        payload = {
            'timestamp': datetime.fromtimestamp(record.created, tz=timezone.utc).isoformat(),
            'level': record.levelname,
            'logger': record.name,
            'request_id': getattr(record, 'request_id', current_request_id()),
            'message': record.getMessage(),
        }
        if record.exc_info:
            payload['exception'] = self.formatException(record.exc_info)
        return json.dumps(payload, ensure_ascii=False)


def json_bad_request(request, exception=None):
    return JsonResponse({'detail': 'Bad request.'}, status=400)


def json_permission_denied(request, exception=None):
    return JsonResponse({'detail': 'Permission denied.'}, status=403)


def json_not_found(request, exception=None):
    return JsonResponse({'detail': 'Not found.'}, status=404)


def json_server_error(request):
    return JsonResponse({'detail': 'Internal server error.'}, status=500)
