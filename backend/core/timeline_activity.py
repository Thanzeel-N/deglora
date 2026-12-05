"""Conservative activity estimates from captured GPS times, never upload times."""
from math import asin, cos, radians, sin, sqrt


def distance(a, b):
    lat1, lat2 = radians(a['latitude']), radians(b['latitude'])
    dlat = lat2 - lat1
    dlon = radians(b['longitude'] - a['longitude'])
    return 12742000 * asin(min(1, sqrt(sin(dlat / 2) ** 2 +
                                      cos(lat1) * cos(lat2) * sin(dlon / 2) ** 2)))


def activity_entries(points, start, end):
    """Stops: >=3 minutes within 75m; gaps: >=5 minutes without usable GPS.

    Poor accuracy (>100m) does not establish a stop. A gap is not evidence of
    a network outage, a stop or the route taken. No extrapolated waiting time.
    """
    valid = []
    for p in sorted(points, key=lambda p: p['timestamp']):
        if not start <= p['timestamp'] <= end:
            continue
        if p.get('accuracy') is not None and p['accuracy'] > 100:
            continue
        if p.get('latitude') is None or p.get('longitude') is None:
            continue
        p = dict(p, latitude=float(p['latitude']), longitude=float(p['longitude']))
        if not valid or p['timestamp'] > valid[-1]['timestamp']:
            valid.append(p)

    entries = []

    def emit(kind, a, b, first=None, last=None):
        seconds = int((b - a).total_seconds())
        if seconds <= 0:
            return
        entries.append({
            'type': kind, 'time': a, 'end_time': b,
            'duration_seconds': seconds,
            'latitude': first['latitude'] if first else None,
            'longitude': first['longitude'] if first else None,
            'end_latitude': last['latitude'] if last else None,
            'end_longitude': last['longitude'] if last else None,
            'notes': {
                'stop': 'Estimated stop within 75 m. GPS cannot confirm the reason for waiting.',
                'travel': 'Movement recorded by GPS. Map shows endpoints, not the exact route.',
                'tracking_gap': 'No reliable GPS samples. Network outage, disabled GPS or app suspension cannot be distinguished.',
            }[kind],
        })

    def chunk_events(chunk):
        if len(chunk) < 2:
            return
        travel_start = 0
        i = 0
        while i < len(chunk) - 1:
            j = i + 1
            while j < len(chunk) and distance(chunk[i], chunk[j]) <= 75:
                j += 1
            last = j - 1
            if (chunk[last]['timestamp'] - chunk[i]['timestamp']).total_seconds() >= 180:
                emit('travel', chunk[travel_start]['timestamp'], chunk[i]['timestamp'], chunk[travel_start], chunk[i])
                emit('stop', chunk[i]['timestamp'], chunk[last]['timestamp'], chunk[i], chunk[last])
                travel_start = last
                i = j
            else:
                i += 1
        emit('travel', chunk[travel_start]['timestamp'], chunk[-1]['timestamp'], chunk[travel_start], chunk[-1])

    previous_time, previous_point = start, None
    chunk = []
    for p in valid:
        if (p['timestamp'] - previous_time).total_seconds() >= 300:
            chunk_events(chunk)
            chunk = []
            emit('tracking_gap', previous_time, p['timestamp'], previous_point, p)
        chunk.append(p)
        previous_time, previous_point = p['timestamp'], p
    chunk_events(chunk)
    if (end - previous_time).total_seconds() >= 300:
        emit('tracking_gap', previous_time, end, previous_point, None)
    return entries
