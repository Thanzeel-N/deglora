"""Persisted place labels; exports never perform network address lookups."""
import re

_COORDINATES = re.compile(r'^[+-]?[\d.eE]+\s*,\s*[+-]?[\d.eE]+(?:\s*\(GPS\))?$', re.I)


def place_label(value):
    label = str(value or '').replace('\U0001f4cd', '').strip()
    if (not label or label.lower() in {'-', 'unknown', 'address unavailable',
                                       'location not recorded', 'visit address pending'}
            or _COORDINATES.fullmatch(label)):
        return ''
    return label[:500]


def report_location(visit):
    saved = place_label(visit.location_name)
    if saved:
        return saved
    if visit.latitude is None or visit.longitude is None:
        return 'Location not recorded'
    return 'Visit address pending'
