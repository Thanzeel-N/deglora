from django.conf import settings
from xml.sax.saxutils import escape
from . import models
from datetime import date, datetime, timedelta
import calendar
import logging
import math
import os
import pytz
import requests as http_requests
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from django.utils import timezone
from django.db import connection, transaction
from rest_framework.exceptions import PermissionDenied, ValidationError
from .fieldwork import session_for_event, validate_capture_time
from .shift_closing import close_stale_shifts, shift_midnight
from .field_history import handed_over_staff_ids, doctor_product_staff_ids, visible_staff_ids
from .doctor_status import with_doctor_status, status_options
from .visit_participation import (participant_filter, participant_doctor_filter,
                                  doctor_recency, due_filter, supervisor_for_visit)
from django.db.models import Sum, Q, Count, Max, Case, When, Value, IntegerField, Exists, OuterRef
from rest_framework import viewsets, generics, status, permissions, filters
from rest_framework.decorators import api_view, permission_classes, action, throttle_classes
from rest_framework.throttling import AnonRateThrottle, UserRateThrottle
from rest_framework.response import Response
from rest_framework.parsers import MultiPartParser, FormParser
from rest_framework_simplejwt.tokens import RefreshToken
from django.shortcuts import get_object_or_404

from .models import (
    User, Hospital, Product, ProductVisualAid, Doctor, HospitalProduct,
    PunchSession, DoctorVisit, LocationLog, StaffHandover,
    EndOfDayFormConfig, EndOfDayResponse,
    Attendance, ExpenseCategory, ExpenseClaim, ExpenseItem, MonthlySalary,
    PhoneOTP, DoctorPreferredProduct, ScheduledVisit, SampleRequest,
    StaffSampleInventory, SampleGivenItem, DoctorUpload, ProductNotification,
    LeaveApplication, GovtHoliday,
)
from .serializers import (
    LoginSerializer, UserSerializer, UserCreateSerializer, StaffProfileUpdateSerializer,
    HospitalSerializer, HospitalDetailSerializer,
    ProductSerializer, ProductVisualAidSerializer,
    DoctorListSerializer, DoctorDetailSerializer, DoctorCreateUpdateSerializer,
    HospitalProductSerializer,
    PunchInSerializer, PunchOutSerializer, PunchSessionSerializer,
    DoctorVisitSerializer, DoctorVisitCreateSerializer, DoctorVisitReportSerializer,
    LocationLogSerializer, LocationLogCreateSerializer,
    EndOfDayFormConfigSerializer, EndOfDayResponseSerializer,
    TimelineEntrySerializer, MapTimelineSerializer,
    AttendanceSerializer, ExpenseCategorySerializer,
    ExpenseClaimSerializer, ExpenseClaimCreateSerializer,
    ExpenseItemSerializer, MonthlySalarySerializer,
    LiveStaffLocationSerializer,
    ScheduledVisitSerializer,
    SampleRequestSerializer, SampleRequestCreateSerializer,
    SampleRequestActionSerializer, SampleSummarySerializer,
    StaffSampleInventorySerializer,
    SampleGivenItemSerializer,
    DoctorUploadSerializer, ProductNotificationSerializer,
    LeaveApplicationSerializer, GovtHolidaySerializer,
)
from .permissions import IsOwner, IsOwnerOrReadOnly, IsOwnerOrSupervisor, IsOwnerOrStaffSelf

logger = logging.getLogger(__name__)
OSRM_BASE_URL = os.environ.get('OSRM_URL', 'http://localhost:5000')

# OSRM & Route Optimization Settings
# FIX: raised default from 100→150 since batch chunks are now parallelized,
# improving route fidelity for long/complex days without adding wall-clock time.
MAX_OSRM_POINTS = int(os.environ.get('MAX_OSRM_POINTS', 150))
OSRM_TIMEOUT = float(os.environ.get('OSRM_TIMEOUT', 3.0))
# FIX: split into two independent circuit breakers so a slow batch-distance
# call doesn't block route-polyline snapping and vice versa.
OSRM_DISTANCE_BREAKER_KEY = 'osrm_distance_breaker_active'
OSRM_ROUTE_BREAKER_KEY = 'osrm_route_breaker_active'
OSRM_OUTAGE_ROUTE_BREAKER_KEY = 'osrm_outage_route_breaker_active'
OSRM_CIRCUIT_BREAKER_TTL = 20  # seconds — matches the actual cache.set() TTL used below
# FIX: outage endpoints are typically farther apart than dense GPS points,
# so they need a longer per-request timeout to let OSRM finish routing.
OSRM_OUTAGE_TIMEOUT = float(os.environ.get('OSRM_OUTAGE_TIMEOUT', 15.0))


def _sample_coordinates(coords, max_pts=MAX_OSRM_POINTS):
    """
    Intelligent GPS Sampling to limit OSRM input size.
    - Preserves the first coordinate (start of route).
    - Preserves the last coordinate (end of route).
    - Evenly samples representative points across the route.
    Returns:
        sampled_coords: list of (lat, lng) tuples
        sample_indices: list of original indices corresponding to each sampled coordinate
    """
    n = len(coords)
    if n <= max_pts:
        return coords, list(range(n))

    step = (n - 1) / (max_pts - 1)
    indices = [round(i * step) for i in range(max_pts)]
    indices[0] = 0
    indices[-1] = n - 1

    unique_indices = []
    for idx in indices:
        if not unique_indices or idx > unique_indices[-1]:
            unique_indices.append(idx)

    sampled_coords = [coords[idx] for idx in unique_indices]
    return sampled_coords, unique_indices


def _haversine_km(lat1, lon1, lat2, lon2):
    """Calculate the great-circle distance between two GPS points in km."""
    R = 6371  # Earth radius in km
    lat1, lon1, lat2, lon2 = map(math.radians, [float(lat1), float(lon1), float(lat2), float(lon2)])
    dlat = lat2 - lat1
    dlon = lon2 - lon1
    a = math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
    return R * 2 * math.asin(math.sqrt(a))

def _outage_osrm_distance(prev, curr, haversine_dist):
    """Return road distance for a GPS outage gap.

    Outage legs use the same OSRM route call as the map polyline so the
    displayed dashed road path and the outage km total are based on the same
    snapped geometry. Falls back to straight-line distance only when OSRM is
    unavailable or returns an implausible detour.
    """
    MAX_OUTAGE_RATIO = 5.0  # outages can legitimately cover more real road distance
                             # than a short leg would, so allow a looser cap than
                             # normal legs, but still reject clearly broken snaps
    route_result = _osrm_route_result([
        (float(prev.latitude), float(prev.longitude)),
        (float(curr.latitude), float(curr.longitude)),
    ], timeout=OSRM_OUTAGE_TIMEOUT, breaker_key=OSRM_OUTAGE_ROUTE_BREAKER_KEY)
    if route_result:
        osrm_dist = route_result.get('distance_km')
        if osrm_dist is not None and (haversine_dist <= 0 or osrm_dist <= haversine_dist * MAX_OUTAGE_RATIO):
            return osrm_dist
    return haversine_dist


def _get_road_distances_for_route_osrm(coords):
    """
    Given a list of (latitude, longitude) tuples, returns a list of leg distances in km
    using OSRM. If OSRM fails or times out, trips the circuit breaker and returns None.

    Fallback Behavior & Gunicorn Timeout Prevention:
    - Uses a fast OSRM_TIMEOUT (1.5s instead of 4.0s).
    - If OSRM is unresponsive or fails, sets OSRM_DISTANCE_BREAKER_KEY in Django cache.
    - Subsequent calls/requests during this window immediately return None without HTTP waiting,
      allowing the API to fall back to Haversine calculations instantly.
    """
    if len(coords) < 2:
        return []
    from django.core.cache import cache

    # Check if distance circuit breaker is active (OSRM failed recently)
    if cache.get(OSRM_DISTANCE_BREAKER_KEY):
        return None

    coord_strings = [f"{lon},{lat}" for lat, lon in coords]
    cache_key = f"osrm_route_{hash(tuple(coord_strings))}"
    cached_val = cache.get(cache_key)
    if cached_val is not None:
        return cached_val

    url = f"{OSRM_BASE_URL}/route/v1/driving/{';'.join(coord_strings)}?overview=false"
    headers = {"User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) fieldwork/1.0"}
    try:
        response = http_requests.get(url, timeout=OSRM_TIMEOUT, headers=headers)
        if response.status_code == 200:
            data = response.json()
            if data.get('code') == 'Ok':
                legs = data['routes'][0]['legs']
                res = [leg['distance'] / 1000.0 for leg in legs]
                cache.set(cache_key, res, 3600)
                return res
    except (http_requests.exceptions.Timeout, http_requests.exceptions.ConnectionError) as e:
        # FIX: trip only the distance breaker — route-polyline snapping
        # uses its own independent breaker key.
        logger.warning(f"OSRM unreachable (using Haversine): {e}")
        try:
            cache.set(OSRM_DISTANCE_BREAKER_KEY, True, OSRM_CIRCUIT_BREAKER_TTL)
        except Exception:
            pass
    except Exception as e:
        # Non-connectivity errors (bad response shape, etc.) — don't trip
        # the global breaker, just fall back for this call.
        logger.warning(f"OSRM batch routing failed (using Haversine): {e}")
    return None


def _get_batch_road_distances(coords, chunk_size=40):
    if len(coords) < 2:
        return []

    from django.core.cache import cache

    if cache.get(OSRM_DISTANCE_BREAKER_KEY):
        return [
            _haversine_km(coords[j][0], coords[j][1], coords[j + 1][0], coords[j + 1][1])
            for j in range(len(coords) - 1)
        ]

    sampled_coords, sample_indices = _sample_coordinates(coords, max_pts=MAX_OSRM_POINTS)

    # Build the list of chunks to request from OSRM
    chunks = []
    i = 0
    while i < len(sampled_coords) - 1:
        chunk = sampled_coords[i:i + chunk_size]
        chunks.append(chunk)
        i += len(chunk) - 1

    def _fetch_chunk(chunk):
        """Fetch OSRM distances for one chunk; fall back to haversine on failure."""
        if cache.get(OSRM_DISTANCE_BREAKER_KEY):
            result = None
        else:
            result = _get_road_distances_for_route_osrm(chunk)
        if result is None:
            # FIX: only this chunk falls back — other chunks still try OSRM,
            # instead of one slow/failed chunk disabling the rest of the day.
            logger.warning('OSRM chunk failed, falling back to haversine for %d points', len(chunk))
            result = [
                _haversine_km(chunk[j - 1][0], chunk[j - 1][1], chunk[j][0], chunk[j][1])
                for j in range(1, len(chunk))
            ]
        return result

    # FIX: parallelize chunk requests — multiple chunks are requested
    # concurrently, reducing total wall-clock time proportionally.
    sampled_road_distances = []
    with ThreadPoolExecutor(max_workers=min(4, len(chunks))) as ex:
        chunk_results = list(ex.map(_fetch_chunk, chunks))
    for chunk_distances in chunk_results:
        sampled_road_distances.extend(chunk_distances)

    if len(coords) == len(sampled_coords):
        return sampled_road_distances

    final_distances = []
    MAX_ROAD_TO_HAVERSINE_RATIO = 3.0

    for seg_idx in range(len(sample_indices) - 1):
        start_orig = sample_indices[seg_idx]
        end_orig = sample_indices[seg_idx + 1]

        raw_haversine_sum = 0.0
        leg_haversines = []
        for j in range(start_orig, end_orig):
            h_dist = _haversine_km(coords[j][0], coords[j][1], coords[j + 1][0], coords[j + 1][1])
            leg_haversines.append(h_dist)
            raw_haversine_sum += h_dist

        osrm_seg_dist = sampled_road_distances[seg_idx] if seg_idx < len(sampled_road_distances) else raw_haversine_sum

        if raw_haversine_sum > 0:
            ratio = osrm_seg_dist / raw_haversine_sum
            ratio = min(max(ratio, 1.0), MAX_ROAD_TO_HAVERSINE_RATIO)
        else:
            ratio = 1.0

        for h_dist in leg_haversines:
            final_distances.append(h_dist * ratio)

    return final_distances


def _calculate_day_stats(session, location_logs):
    """Calculate total km traveled and waiting time from location logs.
    Separates walking, driving, and outage km (GPS gap > 5 minutes).
    Outage distance is excluded from walking/vehicle buckets."""
    total_km = 0.0
    walking_km = 0.0
    vehicle_km = 0.0
    outage_km = 0.0
    gap_seconds = 0.0
    total_waiting_seconds = 0
    STOP_THRESHOLD_KM = 0.08  # raised from 0.05 — 50m was too tight for indoor GPS drift
    STOP_MIN_SECONDS = 120
    WALKING_MAX_KMH = 7.0
    OUTAGE_GAP_SECONDS = 300
    MAX_ROAD_TO_HAVERSINE_RATIO = 3.0
    MAX_PLAUSIBLE_SPEED_KMH = 120.0  # legs implying faster than this are GPS glitches, not travel

    raw_logs = list(location_logs.order_by('timestamp'))
    logs = []
    coords = []
    for log in raw_logs:
        try:
            lat, lng = float(log.latitude), float(log.longitude)
        except (ValueError, TypeError):
            continue
        if not (math.isfinite(lat) and math.isfinite(lng) and -90 <= lat <= 90 and -180 <= lng <= 180):
            continue
        if getattr(log, 'accuracy', None) is not None and log.accuracy > 100:
            continue
        logs.append(log)
        coords.append((lat, lng))

    road_distances = None
    if len(coords) >= 2:
        road_distances = _get_batch_road_distances(coords)

    # Keep the last counted position as the anchor. Advancing it for every
    # sub-80m fix discarded sustained slow travel (e.g. 60m every 15s).
    anchor_index = 0
    pending_indices = [0] if logs else []
    last_displacement = 0.0
    for i in range(1, len(logs)):
        prev = logs[anchor_index]
        curr = logs[i]
        haversine_dist = _haversine_km(prev.latitude, prev.longitude, curr.latitude, curr.longitude)
        time_diff_s = max((curr.timestamp - prev.timestamp).total_seconds(), 0)

        adjacent_gap_s = max((curr.timestamp - logs[i - 1].timestamp).total_seconds(), 0)
        # A gap is missing evidence, even if the device returns to its start.
        if adjacent_gap_s > OUTAGE_GAP_SECONDS:
            gap_seconds += adjacent_gap_s
            dist = _outage_osrm_distance(prev, curr, haversine_dist) if haversine_dist >= STOP_THRESHOLD_KM else 0.0
            total_km += dist
            outage_km += dist
            anchor_index = i
            pending_indices = [i]
            last_displacement = 0.0
            continue
        if time_diff_s > 0 and haversine_dist / time_diff_s * 3600 > MAX_PLAUSIBLE_SPEED_KMH:
            continue

        # Keep the turns of sustained movement. Reset a candidate path when it
        # reverses toward its anchor, so parked jitter is not later released as km.
        if haversine_dist + 0.005 < last_displacement:
            pending_indices = [anchor_index]
        pending_indices.append(i)
        last_displacement = haversine_dist
        accuracy = getattr(curr, 'accuracy', None)
        speed = getattr(curr, 'speed', None)
        moving_fix = accuracy is not None and accuracy <= 25 and speed is not None and speed >= 0.5
        threshold = max(0.005, accuracy / 1000) if moving_fix else STOP_THRESHOLD_KM
        if haversine_dist < threshold:
            if adjacent_gap_s >= STOP_MIN_SECONDS:
                total_waiting_seconds += adjacent_gap_s
            continue

        dist = 0.0
        for a, b in zip(pending_indices, pending_indices[1:]):
            leg = _haversine_km(logs[a].latitude, logs[a].longitude, logs[b].latitude, logs[b].longitude)
            if b == a + 1 and road_distances is not None and a < len(road_distances):
                road_leg = road_distances[a]
                if leg <= road_leg <= leg * MAX_ROAD_TO_HAVERSINE_RATIO:
                    leg = road_leg
            dist += leg

        # Accumulated short fixes use anchor-to-current displacement: summing
        # all intervening jitter would add distance while the device is parked.
        anchor_index = i
        pending_indices = [i]
        last_displacement = 0.0
        total_km += dist

        if time_diff_s > 0:
            speed_kmh = (dist / time_diff_s) * 3600
            if speed_kmh < WALKING_MAX_KMH:
                walking_km += dist
            else:
                vehicle_km += dist
        else:
            vehicle_km += dist

    total_hours = 0
    if session.punch_in_time:
        end_time = session.punch_out_time or timezone.now()
        total_hours = (end_time - session.punch_in_time).total_seconds() / 3600

    return {
        'total_km': round(total_km, 2),
        'walking_km': round(walking_km, 2),
        'vehicle_km': round(vehicle_km, 2),
        'outage_km': round(outage_km, 2),
        'gps_gap_minutes': round(gap_seconds / 60, 1),
        'has_gps_gaps': gap_seconds > 0,
        'total_waiting_minutes': round(total_waiting_seconds / 60, 0),
        'total_hours': round(total_hours, 2),
        'location_points': len(logs),
    }


def _get_tokens_for_user(user, remember_me=False):
    """Generate JWT tokens with optional 30-day lifetime."""
    refresh = RefreshToken.for_user(user)
    if remember_me:
        refresh.set_exp(lifetime=timedelta(days=30))
        refresh.access_token.set_exp(lifetime=timedelta(days=30))
    return refresh


class LoginRateThrottle(AnonRateThrottle):
    scope = 'login'


class ExportRateThrottle(UserRateThrottle):
    scope = 'export'


@api_view(['GET'])
@permission_classes([permissions.AllowAny])
def health_check(request):
    """GET /api/health/ - verifies application and database connectivity without leaking internals."""
    try:
        with connection.cursor() as cursor:
            cursor.execute('SELECT 1')
            cursor.fetchone()
    except Exception:
        logger.exception('Health check database probe failed')
        return Response({'status': 'error'}, status=status.HTTP_503_SERVICE_UNAVAILABLE)
    return Response({'status': 'ok'}, status=status.HTTP_200_OK)


# ─── AUTH ────────────────────────────────────────────────────────────────────

@api_view(['POST'])
@permission_classes([permissions.AllowAny])
@throttle_classes([LoginRateThrottle])
def login_view(request):
    serializer = LoginSerializer(data=request.data)
    serializer.is_valid(raise_exception=True)
    user = serializer.validated_data['user']
    remember_me = serializer.validated_data.get('remember_me', False)
    refresh = _get_tokens_for_user(user, remember_me)
    return Response({
        'access': str(refresh.access_token),
        'refresh': str(refresh),
        'user': UserSerializer(user, context={'request': request}).data,
    })


@api_view(['POST'])
def logout_view(request):
    try:
        refresh_token = request.data.get('refresh')
        if refresh_token:
            token = RefreshToken(refresh_token)
            token.blacklist()
        return Response({'detail': 'Logged out successfully.'}, status=status.HTTP_200_OK)
    except Exception:
        return Response({'detail': 'Logout completed.'}, status=status.HTTP_200_OK)


@api_view(['GET'])
def me_view(request):
    return Response(UserSerializer(request.user, context={'request': request}).data)


@api_view(['PATCH'])
@permission_classes([permissions.IsAuthenticated])
def update_profile_view(request):
    """Staff updates their own profile (name, phone, address, picture)."""
    serializer = StaffProfileUpdateSerializer(request.user, data=request.data, partial=True)
    serializer.is_valid(raise_exception=True)
    serializer.save()
    return Response(UserSerializer(request.user, context={'request': request}).data)


# ─── STAFF / USER ────────────────────────────────────────────────────────────

class StaffViewSet(viewsets.ModelViewSet):
    queryset = User.objects.all()
    permission_classes = [permissions.IsAuthenticated]

    def get_serializer_class(self):
        if self.action == 'create':
            return UserCreateSerializer
        return UserSerializer

    def get_queryset(self):
        user = self.request.user
        if user.role == 'owner':
            qs = User.objects.filter(role='staff')
            active = self.request.query_params.get('active')
            if active in ('true', '1'):
                qs = qs.filter(is_active=True)
            elif active in ('false', '0'):
                qs = qs.filter(is_active=False)
            return qs
        if user.is_supervisor:
            return User.objects.filter(supervisor=user) | User.objects.filter(pk=user.pk)
        return User.objects.filter(pk=user.pk)

    def get_permissions(self):
        if self.action in ['create', 'destroy']:
            return [IsOwner()]
        return super().get_permissions()

    @action(detail=False, methods=['get'])
    def subordinates(self, request):
        """Get staff members under the current supervisor."""
        if not request.user.is_supervisor and request.user.role != 'owner':
            return Response({'detail': 'Not a supervisor.'}, status=status.HTTP_403_FORBIDDEN)
        if request.user.role == 'owner':
            staff = User.objects.filter(role='staff', is_active=True)
        else:
            staff = User.objects.filter(supervisor=request.user, is_active=True)
        return Response(UserSerializer(staff, many=True).data)

    @action(detail=True, methods=['post'], url_path='set-password')
    def set_password(self, request, pk=None):
        """POST /staff/{id}/set-password/  — owner resets a staff member's password or staff changes their own."""
        staff = self.get_object()
        if request.user.role != 'owner' and request.user.pk != staff.pk:
            return Response({'detail': 'You can only change your own password.'}, status=status.HTTP_403_FORBIDDEN)
        new_password = request.data.get('new_password', '').strip()
        if len(new_password) < 6:
            return Response({'detail': 'Password must be at least 6 characters.'}, status=status.HTTP_400_BAD_REQUEST)
        staff.set_password(new_password)
        staff.save()
        return Response({'detail': 'Password updated successfully.'})

    @action(detail=True, methods=['post'], url_path='set-active')
    def set_active(self, request, pk=None):
        """Deactivate/reactivate staff without deleting their historical records."""
        if request.user.role != 'owner':
            return Response({'detail': 'Only owners.'}, status=status.HTTP_403_FORBIDDEN)
        staff = self.get_object()
        is_active = request.data.get('is_active')
        if not isinstance(is_active, bool):
            return Response({'detail': 'is_active must be true or false.'}, status=status.HTTP_400_BAD_REQUEST)
        staff.is_active = is_active
        staff.save(update_fields=['is_active'])
        return Response(UserSerializer(staff, context={'request': request}).data)


# ─── HOSPITAL ────────────────────────────────────────────────────────────────

class HospitalViewSet(viewsets.ModelViewSet):
    queryset = Hospital.objects.all()
    permission_classes = [permissions.IsAuthenticated]
    filter_backends = [filters.SearchFilter]
    search_fields = ['name', 'address', 'contact']

    def get_serializer_class(self):
        if self.action == 'retrieve':
            return HospitalDetailSerializer
        return HospitalSerializer

    def get_queryset(self):
        qs = super().get_queryset()
        user = self.request.user
        # Role-based visibility: derive visible hospitals from the doctors the team has added
        # AND hospitals directly created by the team
        if user.role != 'owner':
            if user.is_supervisor:
                team_ids = list(user.subordinates.values_list('id', flat=True)) + [user.id]
            else:
                supervisor_id = user.supervisor_id
                team_ids = [user.id] + ([supervisor_id] if supervisor_id else [])
            doctor_owner_ids = team_ids
            if self.action in ('list', 'retrieve'):
                doctor_owner_ids = set(team_ids) | doctor_product_staff_ids(user)
            visible_hospital_ids = Doctor.objects.filter(
                created_by_id__in=doctor_owner_ids
            ).values_list('hospital_id', flat=True).distinct()
            created_hospital_ids = Hospital.objects.filter(
                created_by_id__in=team_ids
            ).values_list('id', flat=True)
            from django.db.models import Q
            qs = qs.filter(Q(id__in=visible_hospital_ids) | Q(id__in=created_hospital_ids))
        return qs

    def perform_create(self, serializer):
        serializer.save(created_by=self.request.user)

    @action(detail=True, methods=['get', 'post', 'delete'])
    def products(self, request, pk=None):
        hospital = self.get_object()
        if request.method == 'GET':
            hp = HospitalProduct.objects.filter(hospital=hospital)
            serializer = HospitalProductSerializer(hp, many=True, context={'request': request})
            return Response(serializer.data)
        elif request.method == 'POST':
            product_id = request.data.get('product_id')
            product = get_object_or_404(Product, pk=product_id)
            hp, created = HospitalProduct.objects.get_or_create(hospital=hospital, product=product)
            return Response(
                HospitalProductSerializer(hp, context={'request': request}).data,
                status=status.HTTP_201_CREATED if created else status.HTTP_200_OK,
            )
        elif request.method == 'DELETE':
            product_id = request.data.get('product_id')
            HospitalProduct.objects.filter(hospital=hospital, product_id=product_id).delete()
            return Response(status=status.HTTP_204_NO_CONTENT)


# ─── PRODUCT ─────────────────────────────────────────────────────────────────

class ProductViewSet(viewsets.ModelViewSet):
    queryset = Product.objects.prefetch_related('visual_aids').all()
    serializer_class = ProductSerializer
    parser_classes = [MultiPartParser, FormParser]
    permission_classes = [IsOwnerOrReadOnly]
    search_fields = ['name']


class ProductNotificationViewSet(viewsets.ReadOnlyModelViewSet):
    """View notifications about product updates and sample requests."""
    queryset = ProductNotification.objects.all()
    serializer_class = ProductNotificationSerializer
    permission_classes = [permissions.IsAuthenticated]
    pagination_class = None  # Sliced queryset — pagination must be disabled
    filter_backends = []     # Sliced queryset — filters must be disabled

    def get_queryset(self):
        _create_day_before_holiday_notifications()
        user = self.request.user
        qs = ProductNotification.objects.filter(Q(recipient=user) | Q(recipient__isnull=True))
        return qs.order_by('-created_at')[:20]


class ProductVisualAidViewSet(viewsets.ModelViewSet):
    """CRUD for individual visual aids on a product."""
    serializer_class = ProductVisualAidSerializer
    parser_classes = [MultiPartParser, FormParser]
    permission_classes = [IsOwner]

    def get_queryset(self):
        product_id = self.request.query_params.get('product')
        if product_id:
            return ProductVisualAid.objects.filter(product_id=product_id)
        # Allow detail actions (retrieve, update, destroy) by pk
        if self.kwargs.get('pk'):
            return ProductVisualAid.objects.all()
        return ProductVisualAid.objects.none()

    def perform_create(self, serializer):
        product_id = self.request.data.get('product')
        product = get_object_or_404(Product, pk=product_id)
        serializer.save(product=product)


# ─── DOCTOR ──────────────────────────────────────────────────────────────────

class DoctorViewSet(viewsets.ModelViewSet):
    queryset = Doctor.objects.select_related('hospital', 'created_by').prefetch_related('preferred_products').order_by('name', 'id')
    permission_classes = [permissions.IsAuthenticated]
    filterset_fields = ['hospital']
    search_fields = ['name', 'specialization', 'hospital__name']

    def get_permissions(self):
        if self.action in ('destroy', 'bulk_delete'):
            return [IsOwnerOrSupervisor()]
        return super().get_permissions()

    def get_serializer_class(self):
        if self.action == 'retrieve':
            return DoctorDetailSerializer
        if self.action in ['create', 'update', 'partial_update']:
            return DoctorCreateUpdateSerializer
        return DoctorListSerializer

    def get_queryset(self):
        qs = super().get_queryset()
        user = self.request.user
        today = timezone.localdate()
        recency_user = user if not user.is_owner else None

        # Handle staff / created_by filter
        staff_filter = self.request.query_params.get('created_by') or self.request.query_params.get('staff_id')
        if staff_filter and str(staff_filter).isdigit():
            target_id = int(staff_filter)
            target_user = User.objects.filter(pk=target_id).first()
            if target_user:
                if user.is_owner or (user.is_supervisor and target_id in visible_staff_ids(user)):
                    recency_user = target_user
                sources = list(handed_over_staff_ids(target_user))
                doctor_scope = Q(created_by_id=target_id) | Q(created_by_id__in=sources)
                if target_user.is_supervisor:
                    doctor_scope |= participant_doctor_filter(target_id)
                qs = qs.filter(doctor_scope)
            else:
                qs = qs.filter(created_by_id=target_id)
        # Query filters must narrow access, never bypass the user's scope.
        if user.role != 'owner':
            if self.action in ('list', 'retrieve', 'preferred_products', 'toggle_active'):
                doctor_scope = Q(created_by_id__in=doctor_product_staff_ids(user))
                if user.is_supervisor and self.action in ('list', 'retrieve'):
                    doctor_scope |= participant_doctor_filter(user.pk)
                qs = qs.filter(doctor_scope)
            else:
                qs = qs.filter(created_by_id__in=visible_staff_ids(user))

        # ?mine=true filter — only show doctors created by this user or handed over to this user
        if self.request.query_params.get('mine') == 'true':
            if self.action in ('list', 'retrieve', 'preferred_products', 'toggle_active'):
                doctor_scope = Q(created_by=user) | Q(created_by_id__in=handed_over_staff_ids(user))
                if user.is_supervisor and self.action in ('list', 'retrieve'):
                    doctor_scope |= participant_doctor_filter(user.pk)
                qs = qs.filter(doctor_scope)
            else:
                qs = qs.filter(created_by=user)

        # ?is_active filter: 'true' / 'false' / 'all'
        status_staff_id = recency_user.pk if recency_user else None
        if user.is_supervisor and not staff_filter and self.request.query_params.get('mine') != 'true':
            status_staff_id = None
        qs = with_doctor_status(qs, status_staff_id)
        is_active_param = str(self.request.query_params.get('is_active', '')).lower()
        if is_active_param in ('false', '0', 'inactive'):
            qs = qs.filter(effective_is_active=False)
        elif is_active_param == 'all':
            pass
        elif is_active_param in ('true', '1', 'active'):
            qs = qs.filter(effective_is_active=True)
        elif getattr(self, 'action', None) == 'list':
            qs = qs.filter(effective_is_active=True)

        # ?due=true or ?overdue=true filter
        qs = doctor_recency(qs, recency_user)
        due_param = str(self.request.query_params.get('due', self.request.query_params.get('overdue', ''))).lower()
        if due_param in ('true', '1', 'yes'):
            qs = qs.filter(due_filter(today))

        # ?search=term — manual search if django-filter search not activated
        search = self.request.query_params.get('search')
        if search:
            qs = qs.filter(
                Q(name__icontains=search) |
                Q(specialization__icontains=search) |
                Q(hospital__name__icontains=search)
            )
        return qs

    def perform_create(self, serializer):
        staff = serializer.validated_data.pop('staff_id', self.request.user)
        serializer.save(created_by=staff)

    @action(detail=True, methods=['post'], url_path='toggle-active')
    @transaction.atomic
    def toggle_active(self, request, pk=None):
        doctor = self.get_object()
        doctor = Doctor.objects.select_for_update().get(pk=doctor.pk)
        options = status_options(doctor, request.user)
        selected = request.data.get('staff_ids')
        if selected is not None:
            active = request.data.get('is_active')
            if (not isinstance(active, bool) or not isinstance(selected, list) or
                    not selected or any(type(i) is not int for i in selected)):
                raise ValidationError('Choose staff and specify is_active as true or false.')
            if not set(selected).issubset({option['id'] for option in options}):
                raise ValidationError('Select only staff you manage with current access to this doctor.')
            from .doctor_portfolios import ensure_portfolio
            for staff_id in sorted(set(selected)):
                portfolio = ensure_portfolio(staff_id, doctor)
                portfolio.is_active = active
                portfolio.save(update_fields=['is_active'])
            return Response({'detail': 'Doctor status updated for selected staff.',
                             'activation_options': status_options(doctor, request.user)})
        # Old clients may toggle unshared doctors, but must never silently affect a handover.
        if (StaffHandover.objects.filter(source_id=doctor.created_by_id, revoked_at__isnull=True).exists()
                or models.StaffDoctorPortfolio.objects.filter(doctor=doctor, is_active__isnull=False).exists()):
            raise ValidationError('Choose which staff to update. Please update the app if no selection is shown.')
        if not any(option['id'] == doctor.created_by_id for option in options):
            raise ValidationError('You cannot change this doctor status.')
        doctor.is_active = not doctor.is_active
        doctor.save(update_fields=['is_active'])
        return Response({
            'detail': f"Doctor Dr. {doctor.name} status updated to {'Active' if doctor.is_active else 'Inactive'}.",
            'is_active': doctor.is_active
        })

    @action(detail=True, methods=['post', 'delete'])
    def preferred_products(self, request, pk=None):
        doctor = self.get_object()
        from .doctor_portfolios import product_rows
        rows = product_rows(request, doctor)
        product_id = request.data.get('product_id')
        product = get_object_or_404(Product, pk=product_id)
        if request.method == 'POST':
            if rows.model == models.StaffDoctorProduct:
                from .doctor_portfolios import ensure_portfolio
                staff_id = request.query_params.get('staff_id') or request.query_params.get('created_by') or request.user.pk
                scope = {'portfolio': ensure_portfolio(staff_id, doctor)}
            else:
                scope = {'doctor': doctor}
            rows.model.objects.get_or_create(
                **scope, product=product,
                defaults={'added_by': request.user},
            )
            return Response({'detail': 'Product added to preferred.'}, status=status.HTTP_200_OK)
        elif request.method == 'DELETE':
            rows.filter(product=product).delete()
            return Response({'detail': 'Product removed from preferred.'}, status=status.HTTP_200_OK)
    @action(detail=False, methods=['delete'], url_path='bulk-delete')
    def bulk_delete(self, request):
        doctor_ids = request.data.get('doctor_ids', [])
        if not doctor_ids:
            return Response({'detail': 'No doctor_ids provided.'}, status=status.HTTP_400_BAD_REQUEST)
        qs = self.get_queryset().filter(id__in=doctor_ids)
        deleted_count, _ = qs.delete()
        return Response({'detail': f'Deleted {deleted_count} doctors.'}, status=status.HTTP_200_OK)

# ─── PUNCH ───────────────────────────────────────────────────────────────────


def _auto_close_stale_sessions(user):
    return close_stale_shifts([user.pk])



def _get_absolute_uri(request, url):
    if not url:
        return None
    if request:
        try:
            return request.build_absolute_uri(url)
        except Exception:
            pass
    return url if isinstance(url, str) else str(url)


def _build_timeline_data(staff_id, date_str, request=None):
    try:
        target_date = datetime.strptime(date_str, '%Y-%m-%d').date()
    except ValueError:
        return None

    session = PunchSession.objects.filter(staff_id=staff_id, date=target_date).first()
    if not session:
        return {'entries': [], 'session': None, 'day_stats': None, 'last_location': None}

    entries = []
    # Punch In entry
    entries.append({
        'time': session.punch_in_time,
        'type': 'punch_in',
        'doctor_name': None,
        'hospital_name': None,
        'product_name': None,
        'product_visual_aid': None,
        'visit_id': None,
        'notes': '',
        'latitude': session.start_latitude,
        'longitude': session.start_longitude,
    })

    # Visit entries
    visits = DoctorVisit.objects.filter(
        punch_session=session
    ).select_related('doctor', 'doctor__hospital', 'product_promoted').prefetch_related('products_shown', 'products_shown__visual_aids').order_by('visit_time')

    for visit in visits:
        product_visual_aid = None
        if visit.product_promoted and visit.product_promoted.visual_aid:
            product_visual_aid = _get_absolute_uri(request, visit.product_promoted.visual_aid.url)
        products_shown_list = []
        for p in visit.products_shown.all():
            p_data = {'id': p.id, 'name': p.name}
            if p.visual_aid:
                p_data['visual_aid_url'] = _get_absolute_uri(request, p.visual_aid.url)
            aids = list(p.visual_aids.all())
            if aids:
                p_data['visual_aids'] = [
                    {'id': a.id, 'url': _get_absolute_uri(request, a.image.url), 'caption': a.caption}
                    for a in aids
                ]
            products_shown_list.append(p_data)
        entries.append({
            'time': visit.visit_time,
            'type': 'visit',
            'doctor_name': visit.doctor.name,
            'hospital_name': visit.doctor.hospital.name if visit.doctor.hospital else '',
            'product_name': visit.product_promoted.name if visit.product_promoted else None,
            'product_visual_aid': product_visual_aid,
            'products_shown': products_shown_list,
            'visit_id': visit.id,
            'notes': visit.notes,
            'latitude': visit.latitude,
            'longitude': visit.longitude,
            'activated_asked': visit.activated_asked,
            'sample_asked': visit.sample_asked,
            'sample_given': visit.sample_given,
            'meeting_done_with': visit.meeting_done_with or [],
        })

    if session.punch_out_time:
        entries.append({
            'time': session.punch_out_time,
            'type': 'punch_out',
            'doctor_name': None,
            'hospital_name': None,
            'product_name': None,
            'product_visual_aid': None,
            'visit_id': None,
            'notes': '',
            'latitude': session.end_latitude,
            'longitude': session.end_longitude,
        })

    location_logs = LocationLog.objects.filter(punch_session=session)
    from .timeline_activity import activity_entries
    activity_end = session.punch_out_time or min(
        timezone.now(), timezone.make_aware(datetime.combine(
            session.date + timedelta(days=1), datetime.min.time())))
    entries.extend(activity_entries(
        list(location_logs.values('timestamp', 'latitude', 'longitude', 'accuracy')),
        session.punch_in_time, activity_end))
    entries.sort(key=lambda entry: entry['time'])
    day_stats = _calculate_day_stats(session, location_logs)

    last_log = location_logs.order_by('-timestamp').first()
    last_location = None
    if last_log:
        last_location = {
            'latitude': float(last_log.latitude),
            'longitude': float(last_log.longitude),
            'timestamp': last_log.timestamp.isoformat(),
            'battery_level': last_log.battery_level,
        }

    return {
        'entries': TimelineEntrySerializer(entries, many=True).data,
        'session': PunchSessionSerializer(session).data,
        'day_stats': day_stats,
        'last_location': last_location,
    }


def _broadcast_timeline_and_visits(staff_id, target_date, request=None):
    try:
        from channels.layers import get_channel_layer
        from asgiref.sync import async_to_sync
        channel_layer = get_channel_layer()
        if not channel_layer:
            return
        date_str = target_date.isoformat() if hasattr(target_date, 'isoformat') else str(target_date)
        data = _build_timeline_data(staff_id, date_str, request)
        if data is not None:
            async_to_sync(channel_layer.group_send)(
                f"timeline_{staff_id}_{date_str}",
                {
                    "type": "timeline.update",
                    "payload": data,
                }
            )
        async_to_sync(channel_layer.group_send)(
            "visits_updates",
            {
                "type": "visits.refresh",
                "payload": {"staff_id": staff_id, "date": date_str},
            }
        )
        async_to_sync(channel_layer.group_send)(
            "live_map",
            {"type": "live_map.refresh"}
        )
    except Exception as e:
        import logging
        logging.error(f"WebSocket broadcast error: {e}")


@api_view(['POST'])
@transaction.atomic
def punch_in_view(request):
    serializer = PunchInSerializer(data=request.data)
    serializer.is_valid(raise_exception=True)
    User.objects.select_for_update().get(pk=request.user.pk)
    _auto_close_stale_sessions(request.user)
    client_id = serializer.validated_data.get('client_id')
    if client_id:
        existing = PunchSession.objects.filter(staff=request.user, client_id=client_id).first()
        if existing:
            return Response(PunchSessionSerializer(existing).data)
    captured_at = validate_capture_time(serializer.validated_data.get('captured_at', timezone.now()))
    today = timezone.localdate(captured_at)
    if today != timezone.localdate():
        raise ValidationError({'captured_at': 'Start a new shift online for the current day.'})
    existing = PunchSession.objects.filter(staff=request.user, punch_out_time__isnull=True).first()
    if existing:
        if not client_id:  # legacy retry: return the open shift instead of creating another
            return Response(PunchSessionSerializer(existing).data)
        return Response({'detail': 'An earlier shift is still open. Resolve it before starting another.'}, status=409)
    if PunchSession.objects.filter(staff=request.user, date=today).exists():
        return Response({'detail': 'A shift already exists for this date.'}, status=409)
    lat = serializer.validated_data.get('latitude')
    lng = serializer.validated_data.get('longitude')
    if lat is not None:
        lat = round(float(lat), 7)
    if lng is not None:
        lng = round(float(lng), 7)
    session = PunchSession.objects.create(
        staff=request.user,
        client_id=client_id,
        date=today,
        punch_in_time=captured_at,
        start_latitude=lat,
        start_longitude=lng,
        device_brand=serializer.validated_data.get('device_brand', ''),
        device_model=serializer.validated_data.get('device_model', ''),
        battery_level=serializer.validated_data.get('battery_level'),
    )
    # Create initial location log
    if lat is not None and lng is not None:
        LocationLog.objects.create(
            staff=request.user,
            punch_session=session,
            latitude=lat,
            longitude=lng,
            timestamp=captured_at,
            battery_level=serializer.validated_data.get('battery_level'),
        )

    # Ensure owner attendance view shows IN time immediately after punch-in.
    Attendance.objects.update_or_create(
        staff=request.user,
        date=today,
        defaults={
            'punch_session': session,
            'punch_in_time': session.punch_in_time,
            'punch_out_time': None,
            'total_hours': Decimal('0'),
            'attendance_type': 'present',
            'status': 'approved',
        },
    )

    _broadcast_timeline_and_visits(request.user.id, today, request)

    return Response(PunchSessionSerializer(session).data, status=status.HTTP_201_CREATED)


@api_view(['POST'])
@transaction.atomic
def punch_out_view(request):
    serializer = PunchOutSerializer(data=request.data)
    serializer.is_valid(raise_exception=True)
    # Find the most recent open session — not limited to today so overnight/missed sessions can be closed
    User.objects.select_for_update().get(pk=request.user.pk)
    data = serializer.validated_data
    sessions = PunchSession.objects.filter(staff=request.user)
    if data.get('punch_session'):
        sessions = sessions.filter(pk=data['punch_session'])
    if data.get('session_client_id'):
        sessions = sessions.filter(client_id=data['session_client_id'])
    if not data.get('punch_session') and not data.get('session_client_id'):
        sessions = sessions.filter(punch_out_time__isnull=True)
    session = sessions.order_by('-punch_in_time').first()
    if not session:
        return Response({'detail': 'No active punch session.'}, status=status.HTTP_400_BAD_REQUEST)
    captured_at = validate_capture_time(data.get('captured_at', timezone.now()))
    if captured_at < session.punch_in_time:
        raise ValidationError({'captured_at': 'Punch-out cannot precede punch-in.'})
    _auto_close_stale_sessions(request.user)
    session.refresh_from_db()
    was_auto_closed = session.punch_out_time is not None and Attendance.objects.filter(
        punch_session=session, remarks__startswith='Auto-closed:',
    ).exists()
    if session.punch_out_time:
        # A genuine offline punch-out captured before midnight takes precedence
        # over the automatic estimate, even when it uploads the following day.
        if not (was_auto_closed and captured_at < session.punch_out_time):
            return Response(PunchSessionSerializer(session).data)
    if captured_at > shift_midnight(session):
        raise ValidationError({'captured_at': 'A shift cannot extend beyond midnight.'})
    # Allow force punch-out without EOD form (from dashboard quick button)
    force = request.data.get('force', False)
    if not force and not session.is_closed:
        return Response(
            {'detail': 'Please submit the end-of-day form before punching out.'},
            status=status.HTTP_400_BAD_REQUEST,
        )
    lat = serializer.validated_data.get('latitude')
    lng = serializer.validated_data.get('longitude')
    if lat is not None:
        lat = round(float(lat), 7)
    if lng is not None:
        lng = round(float(lng), 7)
    session.punch_out_time = captured_at
    session.is_closed = True
    session.end_latitude = lat
    session.end_longitude = lng
    battery = serializer.validated_data.get('battery_level')
    if battery is not None:
        session.battery_level = battery
    session.save()

    # Auto-create Attendance record (auto-approved since punch is GPS-verified)
    total_hours = Decimal('0')
    if session.punch_in_time and session.punch_out_time:
        diff = session.punch_out_time - session.punch_in_time
        total_hours = Decimal(str(round(diff.total_seconds() / 3600, 2)))
    Attendance.objects.update_or_create(
        staff=request.user, date=session.date,
        defaults={
            'punch_session': session,
            'punch_in_time': session.punch_in_time,
            'punch_out_time': session.punch_out_time,
            'total_hours': total_hours,
            'attendance_type': 'present',
            'status': 'approved',
            **({'remarks': ''} if was_auto_closed else {}),
        },
    )

    # Final location log
    if lat is not None and lng is not None:
        LocationLog.objects.create(
            staff=request.user,
            punch_session=session,
            latitude=lat,
            longitude=lng,
            timestamp=captured_at,
            battery_level=serializer.validated_data.get('battery_level'),
        )
    _broadcast_timeline_and_visits(request.user.id, session.date, request)

    return Response(PunchSessionSerializer(session).data)


@api_view(['GET'])
def active_session_view(request):
    """Previous-day shifts are automatically closed at midnight."""
    _auto_close_stale_sessions(request.user)
    session = PunchSession.objects.filter(
        staff=request.user, punch_out_time__isnull=True
    ).order_by('-punch_in_time').first()
    if session:
        return Response(PunchSessionSerializer(session).data)
    return Response(None, status=status.HTTP_200_OK)


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
@transaction.atomic
def punch_out_manual_view(request, staff_id, date_str):
    """POST /punch-out-manual/{staff_id}/{date}/ - Owner/supervisor manually punches out a staff member."""
    user = request.user
    if user.role != 'owner' and not user.is_supervisor:
        return Response({'detail': 'Not authorized.'}, status=status.HTTP_403_FORBIDDEN)

    if not _can_view_staff(user, staff_id):
        return Response({'detail': 'Permission denied.'}, status=status.HTTP_403_FORBIDDEN)

    try:
        target_date = datetime.strptime(date_str, '%Y-%m-%d').date()
    except ValueError:
        return Response({'detail': 'Invalid date format. Use YYYY-MM-DD.'}, status=status.HTTP_400_BAD_REQUEST)

    User.objects.select_for_update().get(pk=staff_id)
    session = PunchSession.objects.filter(
        staff_id=staff_id, date=target_date, punch_out_time__isnull=True
    ).first()
    if not session:
        return Response({'detail': 'No active punch session found for this staff on this date.'},
                        status=status.HTTP_404_NOT_FOUND)

    session.punch_out_time = min(timezone.now(), shift_midnight(session))
    session.is_closed = True
    session.save()

    # Auto-create Attendance record (auto-approved since owner manually punched out)
    total_hours = Decimal('0')
    if session.punch_in_time and session.punch_out_time:
        diff = session.punch_out_time - session.punch_in_time
        total_hours = Decimal(str(round(diff.total_seconds() / 3600, 2)))
    Attendance.objects.update_or_create(
        staff_id=staff_id, date=target_date,
        defaults={
            'punch_session': session,
            'punch_in_time': session.punch_in_time,
            'punch_out_time': session.punch_out_time,
            'total_hours': total_hours,
            'status': 'approved',
        },
    )

    _broadcast_timeline_and_visits(staff_id, target_date, request)

    return Response(PunchSessionSerializer(session).data)


# ─── DOCTOR VISIT ────────────────────────────────────────────────────────────

class DoctorVisitViewSet(viewsets.ModelViewSet):
    serializer_class = DoctorVisitSerializer
    parser_classes = [MultiPartParser, FormParser]
    permission_classes = [permissions.IsAuthenticated]

    def get_queryset(self):
        user = self.request.user
        if user.role == 'owner':
            qs = DoctorVisit.objects.select_related(
                'doctor', 'doctor__hospital', 'product_promoted', 'staff'
            ).prefetch_related(
                'products_shown', 'samples_given__product', 'sample_requests__product'
            ).all()
        elif user.is_supervisor:
            subordinate_ids = list(user.subordinates.values_list('id', flat=True)) + [user.id]
            access = Q(staff_id__in=subordinate_ids)
            if self.action in ('list', 'retrieve', 'previous_visits'):
                access |= Q(abm_supervisor=user)
            qs = DoctorVisit.objects.filter(access).select_related(
                'doctor', 'doctor__hospital', 'product_promoted', 'staff'
            ).prefetch_related(
                'products_shown', 'samples_given__product', 'sample_requests__product'
            )
        else:
            qs = DoctorVisit.objects.filter(staff=user).select_related(
                'doctor', 'doctor__hospital', 'product_promoted'
            ).prefetch_related(
                'products_shown', 'samples_given__product', 'sample_requests__product'
            )
        qs = qs.select_related('staff', 'abm_supervisor')
        if self.action == 'list' and self.request.query_params.get('summary') == 'true':
            qs = qs.prefetch_related(None)
        else:
            qs = qs.prefetch_related('products_shown__visual_aids', 'samples_given__staff',
                                     'samples_given__doctor', 'samples_given__visit__doctor')
        doctor_id = self.request.query_params.get('doctor')
        if doctor_id:
            qs = qs.filter(doctor_id=doctor_id)
        staff_id_param = self.request.query_params.get('staff_id')
        if staff_id_param:
            if user.role == 'owner':
                qs = qs.filter(participant_filter(staff_id_param))
            elif user.is_supervisor:
                try:
                    if int(staff_id_param) in subordinate_ids:
                        qs = qs.filter(participant_filter(staff_id_param))
                    else:
                        qs = qs.none()
                except ValueError:
                    qs = qs.none()
            else:
                qs = qs.filter(staff_id=staff_id_param)
        start_date = self.request.query_params.get('start_date')
        end_date = self.request.query_params.get('end_date')
        if start_date:
            try:
                sd = datetime.strptime(start_date, '%Y-%m-%d').date()
                sd_dt = timezone.make_aware(datetime.combine(sd, datetime.min.time()))
                qs = qs.filter(visit_time__gte=sd_dt)
            except (ValueError, TypeError):
                pass
        if end_date:
            try:
                ed = datetime.strptime(end_date, '%Y-%m-%d').date()
                ed_dt = timezone.make_aware(datetime.combine(ed, datetime.max.time()))
                qs = qs.filter(visit_time__lte=ed_dt)
            except (ValueError, TypeError):
                pass
        return qs

    @action(detail=True, methods=['get'], url_path='previous-visits')
    def previous_visits(self, request, pk=None):
        current = self.get_object()
        # Retain role visibility and the original reporting staff, not handover recipients.
        previous = self.get_queryset().filter(
            staff_id=current.staff_id, doctor_id=current.doctor_id,
        ).filter(
            Q(visit_time__lt=current.visit_time) |
            Q(visit_time=current.visit_time, pk__lt=current.pk)
        ).order_by('-visit_time', '-pk')[:5]
        return Response(DoctorVisitSerializer(previous, many=True, context={'request': request}).data)

    def get_serializer_class(self):
        if self.action in ['create', 'update', 'partial_update']:
            return DoctorVisitCreateSerializer
        if self.action == 'list' and self.request.query_params.get('summary') == 'true':
            return DoctorVisitReportSerializer
        return DoctorVisitSerializer

    def perform_create(self, serializer):
        import json as _json
        data = serializer.validated_data
        session = session_for_event(self.request.user, data['visit_time'],
                                    data.pop('punch_session', None),
                                    data.pop('session_client_id', None))
        products_shown_ids = [
            int(p) for p in self.request.data.getlist('products_shown_ids', [])
            if str(p).strip() and str(p).strip().isdigit()
        ]
        extra = {'abm_supervisor_id': supervisor_for_visit(
            self.request.user, data.get('meeting_done_with', []))}
        # Round GPS coordinates to 7 decimal places
        lat = serializer.validated_data.get('latitude')
        lng = serializer.validated_data.get('longitude')
        if lat is not None:
            extra['latitude'] = round(float(lat), 7)
        if lng is not None:
            extra['longitude'] = round(float(lng), 7)
        visit = serializer.save(staff=self.request.user, punch_session=session, **extra)
        ScheduledVisit.objects.filter(staff=self.request.user, doctor=visit.doctor,
            scheduled_date=timezone.localdate(visit.visit_time), is_completed=False).update(is_completed=True)
        # Add products_shown M2M
        if products_shown_ids:
            visit.products_shown.set(products_shown_ids)
        # Create location log for the visit
        if lat is not None and lng is not None:
            LocationLog.objects.create(
                staff=self.request.user,
                punch_session=session,
                latitude=round(float(lat), 7),
                longitude=round(float(lng), 7),
                timestamp=visit.visit_time,
                related_visit=visit,
            )
        # Handle sample_asked items (create SampleRequest records as doctor_asked)
        sample_asked_items_raw = self.request.data.get('sample_asked_items')
        if sample_asked_items_raw and isinstance(sample_asked_items_raw, str):
            try:
                asked_items = _json.loads(sample_asked_items_raw)
                for item in asked_items:
                    product_id = int(item.get('product'))
                    qty = int(item.get('quantity', 1))
                    SampleRequest.objects.create(
                        visit=visit, staff=self.request.user,
                        doctor=visit.doctor, product_id=product_id,
                        quantity_requested=qty,
                        request_type='doctor_asked',
                    )
            except (ValueError, TypeError, KeyError):
                pass
        # Handle sample_given items (create SampleGivenItem + deduct inventory)
        sample_given_items_raw = self.request.data.get('sample_given_items')
        if sample_given_items_raw and isinstance(sample_given_items_raw, str):
            try:
                given_items = _json.loads(sample_given_items_raw)
                for item in given_items:
                    product_id = int(item.get('product'))
                    qty = int(item.get('quantity', 1))
                    SampleGivenItem.objects.create(
                        visit=visit, staff=self.request.user,
                        doctor=visit.doctor,
                        product_id=product_id, quantity=qty,
                    )
                    # Auto-fulfill pending sample request for this doctor & product if one exists
                    pending_req = SampleRequest.objects.filter(
                        doctor=visit.doctor, product_id=product_id, status='pending',
                        request_type='doctor_asked', staff=visit.staff,
                    ).first()
                    if pending_req:
                        pending_req.status = 'fulfilled'
                        pending_req.quantity_given = qty
                        if not pending_req.visit:
                            pending_req.visit = visit
                        pending_req.approved_by = self.request.user
                        pending_req.save()
                    # Deduct from staff inventory
                    inv = StaffSampleInventory.objects.filter(
                        staff=self.request.user, product_id=product_id
                    ).first()
                    if inv and inv.quantity >= qty:
                        inv.quantity -= qty
                        inv.total_given += qty
                        inv.save()
            except (ValueError, TypeError, KeyError):
                pass
            
         # Handle fulfill_request_ids
        fulfill_request_ids_raw = self.request.data.get('fulfill_request_ids')
        if fulfill_request_ids_raw and isinstance(fulfill_request_ids_raw, str):
            try:
                fulfill_ids = _json.loads(fulfill_request_ids_raw)
                for req_id in fulfill_ids:
                    req = SampleRequest.objects.filter(
                       pk=req_id, doctor=visit.doctor, status='pending',
                       staff=visit.staff, request_type='doctor_asked',
                    ).first()
                    if req:
                        req.status = 'fulfilled'
                        req.quantity_given = req.quantity_requested
                        if not req.visit:
                            req.visit = visit
                        req.approved_by = self.request.user
                        req.save()
                        # Deduct from staff inventory
                        inv, _ = StaffSampleInventory.objects.get_or_create(
                            staff=self.request.user, product=req.product,
                            defaults={'quantity': 0, 'total_given': 0},
                        )
                        if inv.quantity >= req.quantity_requested:
                            inv.quantity -= req.quantity_requested
                            inv.total_given += req.quantity_requested
                            inv.save()
                        # Create SampleGivenItem for reporting/log
                        SampleGivenItem.objects.get_or_create(
                            visit=visit, staff=self.request.user,
                            doctor=visit.doctor, product=req.product,
                            defaults={'quantity': req.quantity_requested}
                        )
            except (ValueError, TypeError, KeyError):
                pass

    @transaction.atomic
    def create(self, request, *args, **kwargs):
        """Override create to return full visit data with ID and prevent duplicate visits."""
        User.objects.select_for_update().get(pk=request.user.pk)
        client_id = request.data.get('client_id')
        if client_id:
            existing = DoctorVisit.objects.filter(staff=request.user, client_id=client_id).first()
            if existing:
                return Response(DoctorVisitSerializer(existing, context={'request': request}).data)
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        doctor = serializer.validated_data.get('doctor')
        visit_time = serializer.validated_data.get('visit_time')
        if doctor and visit_time and not client_id:
            from datetime import timedelta
            time_margin_start = visit_time - timedelta(seconds=60)
            time_margin_end = visit_time + timedelta(seconds=60)
            existing = DoctorVisit.objects.filter(
                staff=request.user,
                doctor=doctor,
                visit_time__range=(time_margin_start, time_margin_end)
            ).first()
            if existing:
                _broadcast_timeline_and_visits(existing.staff_id, existing.visit_time.date(), request)
                response_serializer = DoctorVisitSerializer(existing, context={'request': request})
                return Response(response_serializer.data, status=status.HTTP_200_OK)

        self.perform_create(serializer)
        visit = serializer.instance
        _broadcast_timeline_and_visits(visit.staff_id, visit.visit_time.date(), request)
        response_serializer = DoctorVisitSerializer(visit, context={'request': request})
        return Response(response_serializer.data, status=status.HTTP_201_CREATED)

    def perform_update(self, serializer):
        import json as _json
        extra = {}
        if 'meeting_done_with' in serializer.validated_data:
            extra['abm_supervisor_id'] = supervisor_for_visit(
                serializer.instance.staff, serializer.validated_data['meeting_done_with'],
                serializer.instance)
        
        visit = serializer.save(**extra)
        
        # Products shown
        if 'products_shown_ids' in self.request.data:
            products_shown_ids = [
                int(p) for p in self.request.data.getlist('products_shown_ids', [])
                if str(p).strip() and str(p).strip().isdigit()
            ]
            visit.products_shown.set(products_shown_ids)

        # Handle sample_asked_items
        sample_asked_items_raw = self.request.data.get('sample_asked_items')
        if sample_asked_items_raw is not None and isinstance(sample_asked_items_raw, str):
            try:
                asked_items = _json.loads(sample_asked_items_raw)
                # clear old ones and recreate
                SampleRequest.objects.filter(visit=visit, request_type='doctor_asked').delete()
                for item in asked_items:
                    product_id = int(item.get('product'))
                    qty = int(item.get('quantity', 1))
                    SampleRequest.objects.create(
                        visit=visit, staff=self.request.user,
                        doctor=visit.doctor, product_id=product_id,
                        quantity_requested=qty,
                        request_type='doctor_asked',
                    )
            except (ValueError, TypeError, KeyError):
                pass

        # Revert existing sample given items and fulfilled requests before applying new updates
        sample_given_items_raw = self.request.data.get('sample_given_items')
        fulfill_request_ids_raw = self.request.data.get('fulfill_request_ids')
                
        if (sample_given_items_raw is not None and isinstance(sample_given_items_raw, str)) or \
           (fulfill_request_ids_raw is not None and isinstance(fulfill_request_ids_raw, str)):
            # Revert existing inventory deductions from SampleGivenItem and fulfilled statusv
            existing_given = SampleGivenItem.objects.filter(visit=visit)
            for eg in existing_given:
                inv = StaffSampleInventory.objects.filter(staff=self.request.user, product_id=eg.product_id).first()
                if inv:
                    inv.quantity += eg.quantity
                    inv.total_given = max(0, inv.total_given - eg.quantity)
                    inv.save()
                fulfilled_reqs = SampleRequest.objects.filter(
                    doctor=visit.doctor, product_id=eg.product_id, status='fulfilled',
                    staff=visit.staff, request_type='doctor_asked',
                )
                for ef in fulfilled_reqs:
                    if ef.notes == 'Given directly during visit' and ef.visit == visit:
                        ef.delete()
                    else:
                        ef.status = 'pending'
                        ef.quantity_given = 0
                        ef.approved_by = None
                        ef.save()
                
            existing_given.delete()

            # Revert any remaining SampleRequests fulfilled on this visit back to pending without clearing visit link
            existing_fulfilled = SampleRequest.objects.filter(
                visit=visit, status='fulfilled', staff=visit.staff, request_type='doctor_asked')
            for ef in existing_fulfilled:
                if ef.notes == 'Given directly during visit':
                    ef.delete()
                else:
                    ef.status = 'pending'
                    ef.quantity_given = 0
                    ef.approved_by = None
                    ef.save()

        # Handle sample_given_items
        if sample_given_items_raw is not None and isinstance(sample_given_items_raw, str):
            try:
                given_items = _json.loads(sample_given_items_raw)
                for item in given_items:
                    product_id = int(item.get('product'))
                    qty = int(item.get('quantity', 1))
                    SampleGivenItem.objects.create(
                        visit=visit, staff=self.request.user,
                        doctor=visit.doctor, product_id=product_id, quantity=qty,
                    )
                    # Auto-fulfill pending sample request for this doctor & product regardless of requested quantity
                    pending_req = SampleRequest.objects.filter(
                        doctor=visit.doctor, product_id=product_id, status='pending',
                        request_type='doctor_asked', staff=visit.staff,
                    ).first()
                    if pending_req:
                        pending_req.status = 'fulfilled'
                        pending_req.quantity_given = qty
                        if not pending_req.visit:
                            pending_req.visit = visit
                        pending_req.approved_by = self.request.user
                        pending_req.save()
                    inv = StaffSampleInventory.objects.filter(
                        staff=self.request.user, product_id=product_id
                    ).first()
                    if inv and inv.quantity >= qty:
                        inv.quantity -= qty
                        inv.total_given += qty
                        inv.save()
            except (ValueError, TypeError, KeyError):
                pass
        # Handle fulfill_request_ids
        
        if fulfill_request_ids_raw is not None and isinstance(fulfill_request_ids_raw, str):
            try:
                fulfill_ids = _json.loads(fulfill_request_ids_raw)
                for req_id in fulfill_ids:
                    req = SampleRequest.objects.filter(
                        pk=req_id, doctor=visit.doctor, status='pending',
                        staff=visit.staff, request_type='doctor_asked',
                    ).first()
                    if req:
                        req.status = 'fulfilled'
                        req.quantity_given = req.quantity_requested
                        if not req.visit:
                            req.visit = visit
                        req.approved_by = self.request.user
                        req.save()
                        # Deduct from staff inventory
                        inv, _ = StaffSampleInventory.objects.get_or_create(
                            staff=self.request.user, product=req.product,
                            defaults={'quantity': 0, 'total_given': 0},
                        )
                        if inv.quantity >= req.quantity_requested:
                            inv.quantity -= req.quantity_requested
                            inv.total_given += req.quantity_requested
                            inv.save()
                        # Create SampleGivenItem for reporting/log
                        SampleGivenItem.objects.get_or_create(
                            visit=visit, staff=self.request.user,
                            doctor=visit.doctor, product=req.product,
                            defaults={'quantity': req.quantity_requested}
                        )
            except (ValueError, TypeError, KeyError):
                pass

    def update(self, request, *args, **kwargs):
        partial = kwargs.pop('partial', False)
        instance = self.get_object()
        serializer = self.get_serializer(instance, data=request.data, partial=partial)
        serializer.is_valid(raise_exception=True)
        self.perform_update(serializer)
        
        visit = serializer.instance
        _broadcast_timeline_and_visits(visit.staff_id, visit.visit_time.date(), request)
        response_serializer = DoctorVisitSerializer(visit, context={'request': request})
        return Response(response_serializer.data)

    def perform_destroy(self, instance):
        staff_id = instance.staff_id
        visit_date = instance.visit_time.date()
        super().perform_destroy(instance)
        try:
            _broadcast_timeline_and_visits(staff_id, visit_date, self.request)
        except Exception as e:
            logging.error(f"Error broadcasting visit destruction: {e}")

# ─── LOCATION LOG ────────────────────────────────────────────────────────────
@api_view(['POST'])
def location_log_create(request):
    serializer = LocationLogCreateSerializer(data=request.data)
    serializer.is_valid(raise_exception=True)
    data = serializer.validated_data
    captured_at = data.get('timestamp', timezone.now())
    session = session_for_event(request.user, captured_at,
                                data.pop('punch_session', None), data.pop('session_client_id', None))
    client_id = data.get('client_id')
    if client_id:
        existing = LocationLog.objects.filter(staff=request.user, client_id=client_id).first()
        if existing:
            return Response(LocationLogSerializer(existing).data)

    prev_log = None
    if session:
        prev_log = LocationLog.objects.filter(punch_session=session).order_by('-timestamp').first()

    log = serializer.save(staff=request.user, punch_session=session)

    # Calculate OSRM road-snapped leg for live movement broadcast
    snapped_leg = None
    if prev_log:
        try:
            endpoints = [
                (float(prev_log.latitude), float(prev_log.longitude)),
                (float(log.latitude), float(log.longitude)),
            ]
            routed = _osrm_route_path(endpoints)
            snapped_leg = routed if (routed and len(routed) >= 2) else [
                [float(prev_log.latitude), float(prev_log.longitude)],
                [float(log.latitude), float(log.longitude)]
            ]
        except Exception as e:
            logger.warning('OSRM live leg snap failed: %s', e)
            snapped_leg = [
                [float(prev_log.latitude), float(prev_log.longitude)],
                [float(log.latitude), float(log.longitude)]
            ]

    # Broadcast to channels for live movement
    from channels.layers import get_channel_layer
    from asgiref.sync import async_to_sync
    channel_layer = get_channel_layer()
    if channel_layer:
        async_to_sync(channel_layer.group_send)(
            "live_map",
            {"type": "live_map.refresh"}
        )
        date_str = session.date.isoformat() if session else timezone.localdate().isoformat()
        async_to_sync(channel_layer.group_send)(
            f"timeline_{request.user.id}_{date_str}",
            {
                "type": "timeline.location",
                "payload": {
                    "last_location": {
                        "latitude": float(log.latitude),
                        "longitude": float(log.longitude),
                        "timestamp": log.timestamp.isoformat(),
                        "battery_level": log.battery_level,
                        "snapped_leg": snapped_leg,
                    }
                }
            }
        )

    return Response(serializer.data, status=status.HTTP_201_CREATED)


@api_view(['POST'])
@transaction.atomic
def location_log_batch(request):
    """Acknowledge points individually so one invalid fix cannot block the queue."""
    points = request.data.get('points')
    if not isinstance(points, list) or not 1 <= len(points) <= 100:
        raise ValidationError({'points': 'Send between 1 and 100 points.'})
    User.objects.select_for_update().get(pk=request.user.pk)
    accepted, rejected = [], []
    touched_sessions = set()
    for point in points:
        client_id = point.get('client_id') if isinstance(point, dict) else None
        try:
            serializer = LocationLogCreateSerializer(data=point)
            serializer.is_valid(raise_exception=True)
            data = serializer.validated_data
            if not client_id or 'timestamp' not in data:
                raise ValidationError('client_id and timestamp are required for queued points.')
            if LocationLog.objects.filter(staff=request.user, client_id=client_id).exists():
                accepted.append(client_id)
                continue
            session = session_for_event(request.user, data.get('timestamp'),
                                        data.pop('punch_session', None), data.pop('session_client_id', None))
            related_visit = data.get('related_visit')
            if related_visit and related_visit.staff_id != request.user.id:
                raise ValidationError('Visit belongs to another staff member.')
            serializer.save(staff=request.user, punch_session=session)
            touched_sessions.add(session.id)
            accepted.append(client_id)
        except ValidationError as exc:
            rejected.append({'client_id': client_id, 'error': exc.detail})
    def notify_locations():
        try:
            from channels.layers import get_channel_layer
            from asgiref.sync import async_to_sync
            layer = get_channel_layer()
            if not layer:
                return
            async_to_sync(layer.group_send)('live_map', {'type': 'live_map.refresh'})
            for session in PunchSession.objects.filter(pk__in=touched_sessions):
                latest = LocationLog.objects.filter(punch_session=session).order_by('-timestamp', '-id').first()
                if latest:
                    async_to_sync(layer.group_send)(f'timeline_{session.staff_id}_{session.date.isoformat()}', {
                        'type': 'timeline.location', 'payload': {'last_location': {
                            'latitude': float(latest.latitude), 'longitude': float(latest.longitude),
                            'timestamp': latest.timestamp.isoformat(), 'battery_level': latest.battery_level,
                        }},
                    })
        except Exception:
            logger.exception('Queued location notification failed')
    if touched_sessions:
        transaction.on_commit(notify_locations)
    return Response({'accepted_ids': accepted, 'rejected': rejected})


@api_view(['GET'])
def location_log_by_staff_date(request, staff_id, date_str):
    """GET /location-log/{staff_id}/{date}/"""
    if not _can_view_staff(request.user, staff_id):
        return Response({'detail': 'Permission denied.'}, status=status.HTTP_403_FORBIDDEN)
    try:
        target_date = datetime.strptime(date_str, '%Y-%m-%d').date()
    except ValueError:
        return Response({'detail': 'Invalid date format. Use YYYY-MM-DD.'}, status=status.HTTP_400_BAD_REQUEST)
    start_dt = timezone.make_aware(datetime.combine(target_date, datetime.min.time()))
    end_dt = timezone.make_aware(datetime.combine(target_date, datetime.max.time()))
    logs = LocationLog.objects.filter(staff_id=staff_id, timestamp__range=(start_dt, end_dt))
    return Response(LocationLogSerializer(logs, many=True).data)


# ─── TIMELINE ────────────────────────────────────────────────────────────────

@api_view(['GET'])
def timeline_view(request, staff_id, date_str):
    """GET /timeline/{staff_id}/{date}/ - Returns the daily timeline."""
    if not _can_view_staff(request.user, staff_id):
        return Response({'detail': 'Permission denied.'}, status=status.HTTP_403_FORBIDDEN)
    data = _build_timeline_data(staff_id, date_str, request)
    if data is None:
        return Response({'detail': 'Invalid date format. Use YYYY-MM-DD.'}, status=status.HTTP_400_BAD_REQUEST)

    return Response(data)

# ─── MAP TIMELINE ────────────────────────────────────────────────────────────

def _decode_polyline(encoded):
    """Decode a Google-encoded polyline string into a list of [lat, lng] pairs."""
    points = []
    index = lat = lng = 0
    while index < len(encoded):
        for attr in ('lat', 'lng'):
            shift = result = 0
            while True:
                b = ord(encoded[index]) - 63
                index += 1
                result |= (b & 0x1F) << shift
                shift += 5
                if b < 0x20:
                    break
            delta = ~(result >> 1) if (result & 1) else (result >> 1)
            if attr == 'lat':
                lat += delta
            else:
                lng += delta
        points.append([lat / 1e5, lng / 1e5])
    return points


def _downsample(points, max_pts=50):
    """Return at most max_pts items from the list, evenly spaced, always keeping first and last."""
    if len(points) <= max_pts:
        return points
    step = (len(points) - 1) / (max_pts - 1)
    return [points[round(i * step)] for i in range(max_pts)]


def _osrm_route_result(coords, timeout=None, breaker_key=OSRM_ROUTE_BREAKER_KEY):
    """Return OSRM route geometry and distance for sparse coordinate pairs."""
    if len(coords) < 2:
        return None
    if timeout is None:
        timeout = OSRM_TIMEOUT
    from django.core.cache import cache
    if cache.get(breaker_key):
        return None

    coord_strings = [f"{lng},{lat}" for lat, lng in coords]
    cache_key = f"osrm_route_result_{hash(tuple(coord_strings))}"
    cached_val = cache.get(cache_key)
    if cached_val is not None:
        return cached_val

    try:
        resp = http_requests.get(
            f'{OSRM_BASE_URL}/route/v1/driving/{";".join(coord_strings)}',
            params={'overview': 'full', 'geometries': 'polyline'},
            timeout=timeout,
        )
        data = resp.json()
        code = data.get('code')
        if code == 'Ok' and data.get('routes'):
            route = data['routes'][0]
            geometry = route.get('geometry', '')
            if geometry:
                result = {
                    'route': _decode_polyline(geometry),
                    'distance_km': float(route.get('distance', 0)) / 1000.0,
                }
                cache.set(cache_key, result, 3600)
                return result
        else:
            logger.warning('OSRM route returned code=%s for coords=%s', code, coords)
    except (http_requests.exceptions.Timeout, http_requests.exceptions.ConnectionError) as e:
        logger.warning('OSRM route unreachable: %s', e)
        try:
            cache.set(breaker_key, True, OSRM_CIRCUIT_BREAKER_TTL)
        except Exception:
            pass
    except Exception as e:
        logger.warning('OSRM route failed: %s', e)
    return None


def _osrm_route_path(coords, timeout=None):
    """Road-snapped path between sparse points (e.g. outage endpoints) via
    OSRM's route API. Works with just two points — no dense GPS trace needed.
    Checks the route circuit breaker so a known-down OSRM doesn't stall the request.
    FIX: accepts a timeout override — outage legs use OSRM_OUTAGE_TIMEOUT
    since the endpoints are farther apart and need more routing time."""
    result = _osrm_route_result(coords, timeout=timeout)
    if result:
        return result.get('route')
    return None

    if len(coords) < 2:
        return None
    if timeout is None:
        timeout = OSRM_TIMEOUT
    from django.core.cache import cache
    if cache.get(OSRM_ROUTE_BREAKER_KEY):
        return None
    coord_strings = [f"{lng},{lat}" for lat, lng in coords]
    # FIX: cache route-path responses so repeated outage-leg lookups for the
    # same coordinate pair don't re-hit OSRM (e.g. page refreshes).
    cache_key = f"osrm_route_path_{hash(tuple(coord_strings))}"
    cached_val = cache.get(cache_key)
    if cached_val is not None:
        return cached_val
    try:
        resp = http_requests.get(
            f'{OSRM_BASE_URL}/route/v1/driving/{";".join(coord_strings)}',
            params={'overview': 'full', 'geometries': 'polyline'},
            timeout=timeout,
        )
        data = resp.json()
        code = data.get('code')
        if code == 'Ok' and data.get('routes'):
            geometry = data['routes'][0].get('geometry', '')
            if geometry:
                decoded = _decode_polyline(geometry)
                cache.set(cache_key, decoded, 3600)
                return decoded
        else:
            logger.warning('OSRM route path returned code=%s for coords=%s', code, coords)
    except (http_requests.exceptions.Timeout, http_requests.exceptions.ConnectionError) as e:
        # FIX: trip only the route breaker — batch-distance snapping
        # uses its own independent breaker key.
        logger.warning('OSRM route path unreachable: %s', e)
        try:
            cache.set(OSRM_ROUTE_BREAKER_KEY, True, OSRM_CIRCUIT_BREAKER_TTL)
        except Exception:
            pass
    except Exception as e:
        logger.warning('OSRM route path failed: %s', e)
    return None


def _osrm_outage_route_path(coords):
    result = _osrm_route_result(
        coords,
        timeout=OSRM_OUTAGE_TIMEOUT,
        breaker_key=OSRM_OUTAGE_ROUTE_BREAKER_KEY,
    )
    if result:
        return result.get('route')
    return None


def _osrm_match_route(path_points):
    """Call OSRM match API to snap GPS points to roads. Returns list of [lat, lng] pairs.
    FIX: checks the route circuit breaker so a known-down OSRM is skipped immediately."""
    if len(path_points) < 2:
        return None

    from django.core.cache import cache
    # FIX: previously had no breaker check — would always attempt OSRM
    # even when the server was known to be down, wasting request time.
    if cache.get(OSRM_ROUTE_BREAKER_KEY):
        return None

    # Downsample to at most 100 points to keep the single-batch request fast
    path_points = _downsample(path_points, max_pts=100)

    coords_str = ';'.join(
        f"{p['longitude']},{p['latitude']}" for p in path_points
    )
    timestamps_str = ';'.join(
        str(int(datetime.fromisoformat(p['timestamp'].replace('Z', '+00:00')).timestamp()))
        if isinstance(p['timestamp'], str)
        else str(int(p['timestamp'].timestamp()))
        for p in path_points
    )
    radiuses_str = ';'.join(['25'] * len(path_points))

    try:
        resp = http_requests.get(
            f'{OSRM_BASE_URL}/match/v1/driving/{coords_str}',
            params={
                'overview': 'full',
                'geometries': 'polyline',
                'timestamps': timestamps_str,
                'radiuses': radiuses_str,
            },
            timeout=3,
        )
        data = resp.json()
        if data.get('code') == 'Ok' and data.get('matchings'):
            coords = []
            for matching in data['matchings']:
                geometry = matching.get('geometry', '')
                if geometry:
                    coords.extend(_decode_polyline(geometry))
            return coords if coords else None
    except (http_requests.exceptions.Timeout, http_requests.exceptions.ConnectionError) as e:
        # FIX: trip the route breaker on connectivity failures so subsequent
        # match calls skip immediately instead of timing out individually.
        logger.warning('OSRM match unreachable: %s', e)
        try:
            cache.set(OSRM_ROUTE_BREAKER_KEY, True, OSRM_CIRCUIT_BREAKER_TTL)
        except Exception:
            pass
    except Exception as e:
        # Fix (Issue 8d): was `except Exception: pass` — silently hid
        # rate-limit blocks and network failures, causing routes to
        # silently degrade to raw GPS polylines with no log trace.
        logger.warning('OSRM match failed: %s', e)
    return None


@api_view(['GET'])
def map_timeline_view(request, staff_id, date_str):
    """GET /map-timeline/{staff_id}/{date}/ - Returns map data for the day."""
    if not _can_view_staff(request.user, staff_id):
        return Response({'detail': 'Permission denied.'}, status=status.HTTP_403_FORBIDDEN)
    try:
        target_date = datetime.strptime(date_str, '%Y-%m-%d').date()
    except ValueError:
        return Response({'detail': 'Invalid date format. Use YYYY-MM-DD.'}, status=status.HTTP_400_BAD_REQUEST)

    session = PunchSession.objects.filter(staff_id=staff_id, date=target_date).first()
    if not session:
        return Response({'punch_in': None, 'punch_out': None, 'visits': [], 'path': [], 'road_route': None})

    punch_in = {
        'latitude': session.start_latitude,
        'longitude': session.start_longitude,
        'time': session.punch_in_time,
    }
    punch_out = None
    if session.punch_out_time:
        punch_out = {
            'latitude': session.end_latitude,
            'longitude': session.end_longitude,
            'time': session.punch_out_time,
        }

    visits = DoctorVisit.objects.filter(
        punch_session=session
    ).select_related('doctor', 'doctor__hospital', 'product_promoted').prefetch_related(
        'products_shown', 'samples_given__product', 'sample_requests__product'
    )
    visit_data = DoctorVisitSerializer(visits, many=True, context={'request': request}).data

    path = LocationLog.objects.filter(punch_session=session).order_by('timestamp')
    path_data = LocationLogSerializer(path, many=True).data

    # Group path by activity (walk, drive, outage)
    raw_segments = []
    if len(path_data) >= 2:
        current_state = None
        current_segment_points = []
        for i in range(len(path_data) - 1):
            p1 = path_data[i]
            p2 = path_data[i + 1]

            t1_str = p1['timestamp'].replace('Z', '+00:00')
            t2_str = p2['timestamp'].replace('Z', '+00:00')
            t1 = datetime.fromisoformat(t1_str)
            t2 = datetime.fromisoformat(t2_str)

            time_diff_s = abs((t2 - t1).total_seconds())

            is_outage = False
            is_drive = False
            if time_diff_s > 300:
                is_outage = True
            elif time_diff_s > 0:
                dist_km = _haversine_km(p1['latitude'], p1['longitude'], p2['latitude'], p2['longitude'])
                speed_kmh = (dist_km / (time_diff_s / 3600))
                is_drive = speed_kmh >= 7.0

            next_state = 'outage' if is_outage else ('drive' if is_drive else 'walk')

            if not current_segment_points:
                current_segment_points.append(p1)
                current_state = next_state

            if next_state == current_state:
                current_segment_points.append(p2)
            else:
                raw_segments.append({'state': current_state, 'points': list(current_segment_points)})
                current_state = next_state
                current_segment_points = [p1, p2]

        if current_segment_points and len(current_segment_points) >= 2:
            raw_segments.append({'state': current_state, 'points': list(current_segment_points)})

    # Snap all segments to roads using OSRM in parallel.
    # FIX: split into two separate executor pools so a slow outage call
    # (which uses the longer OSRM_OUTAGE_TIMEOUT) can't time out and
    # force walk/drive segments back to raw GPS.
    # drive/walk → OSRM match API (dense GPS trace)
    # outage     → OSRM route API (2-point sparse call, follows roads through the gap)
    def _snap_walk_drive(indexed_seg):
        order, seg = indexed_seg
        state = seg['state']
        pts = seg['points']
        raw = [[float(p['latitude']), float(p['longitude'])] for p in pts]
        if len(pts) < 2:
            return (order, {'state': state, 'route': raw})
        snapped = _osrm_match_route(pts)
        return (order, {'state': state, 'route': snapped if (snapped and len(snapped) >= 2) else raw})

    def _snap_outage(indexed_seg):
        order, seg = indexed_seg
        pts = seg['points']
        raw = [[float(p['latitude']), float(p['longitude'])] for p in pts]
        if len(pts) < 2:
            return (order, {'state': 'outage', 'route': raw})
        endpoints = [
            (float(pts[0]['latitude']), float(pts[0]['longitude'])),
            (float(pts[-1]['latitude']), float(pts[-1]['longitude'])),
        ]
        routed = _osrm_outage_route_path(endpoints)
        return (order, {'state': 'outage', 'route': routed if (routed and len(routed) >= 2) else raw})

    road_segments = []
    if raw_segments:
        # Tag each segment with its chronological index so we can merge
        # results from both pools back in the original order.
        wd_indexed = [(i, s) for i, s in enumerate(raw_segments) if s['state'] != 'outage']
        out_indexed = [(i, s) for i, s in enumerate(raw_segments) if s['state'] == 'outage']
        all_results = {}

        # Pool 1: walk/drive segments — existing 5s timeout, up to 8 workers
        if wd_indexed:
            try:
                with ThreadPoolExecutor(max_workers=min(8, len(wd_indexed))) as ex:
                    for order, result in ex.map(_snap_walk_drive, wd_indexed, timeout=5):
                        all_results[order] = result
            except Exception as e:
                logger.warning('OSRM walk/drive snap failed, falling back to raw GPS: %s', e)
                for idx, seg in wd_indexed:
                    if idx not in all_results:
                        all_results[idx] = {
                            'state': seg['state'],
                            'route': [[float(p['latitude']), float(p['longitude'])] for p in seg['points']],
                        }

        # Pool 2: outage segments — longer timeout (~10s) to accommodate
        # OSRM_OUTAGE_TIMEOUT per-request, up to 4 workers
        if out_indexed:
            try:
                with ThreadPoolExecutor(max_workers=min(4, len(out_indexed))) as ex:
                    for order, result in ex.map(_snap_outage, out_indexed):
                        all_results[order] = result
            except Exception as e:
                logger.warning('OSRM outage snap failed, falling back to raw GPS: %s', e)
                for idx, seg in out_indexed:
                    if idx not in all_results:
                        all_results[idx] = {
                            'state': seg['state'],
                            'route': [[float(p['latitude']), float(p['longitude'])] for p in seg['points']],
                        }

        # Merge back in chronological order
        road_segments = [all_results[i] for i in sorted(all_results.keys())]

    # Build road_route by merging all road_segments (walk, drive, outage).
    # road_segments already OSRM-snaps outage legs via _osrm_route_path, so
    # the merged polyline follows roads through GPS gaps — no straight lines.
    # The Flutter frontend reads road_route, so no frontend change is needed.
    road_route = None
    if road_segments:
        merged: list = []
        for seg in road_segments:
            seg_route = seg.get('route') or []
            if not seg_route:
                continue
            if not merged:
                merged.extend(seg_route)
            else:
                # Skip first point of next segment to avoid duplicate at join
                merged.extend(seg_route[1:])
        if len(merged) >= 2:
            road_route = merged
    # Fallback: raw GPS polyline if no road_segments were produced
    if road_route is None and len(path_data) >= 2:
        road_route = [[float(p['latitude']), float(p['longitude'])] for p in path_data]

    return Response({
        'punch_in': punch_in,
        'punch_out': punch_out,
        'visits': visit_data,
        'path': path_data,
        'road_route': road_route,
        'road_segments': road_segments,
        'day_stats': _calculate_day_stats(session, path),
    })


# ─── END OF DAY ──────────────────────────────────────────────────────────────

class EndOfDayFormConfigViewSet(viewsets.ModelViewSet):
    queryset = EndOfDayFormConfig.objects.filter(is_active=True)
    serializer_class = EndOfDayFormConfigSerializer
    permission_classes = [IsOwnerOrReadOnly]


@api_view(['POST'])
def close_day_view(request):
    """Submit end-of-day form and close the session."""
    session = PunchSession.objects.filter(
        staff=request.user, punch_out_time__isnull=True
    ).first()
    if not session:
        return Response({'detail': 'No active punch session.'}, status=status.HTTP_400_BAD_REQUEST)
    if session.is_closed:
        return Response({'detail': 'Session already closed.'}, status=status.HTTP_400_BAD_REQUEST)

    responses_data = request.data.get('responses', {})

    # Validate required fields
    required_fields = EndOfDayFormConfig.objects.filter(is_active=True, is_required=True)
    for field in required_fields:
        if str(field.id) not in responses_data and field.label not in responses_data:
            return Response(
                {'detail': f'Field "{field.label}" is required.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

    EndOfDayResponse.objects.create(
        punch_session=session,
        staff=request.user,
        responses=responses_data,
    )
    session.is_closed = True
    session.save()
    return Response({'detail': 'Day closed successfully.'}, status=status.HTTP_200_OK)


# ─── DASHBOARD STATS ─────────────────────────────────────────────────────────

def _today_visit_filter(date_obj):
    """Return Q filter for DoctorVisit.visit_time covering the full local day."""
    tz = pytz.timezone('Asia/Kolkata')
    start = tz.localize(datetime.combine(date_obj, datetime.min.time()))
    end = tz.localize(datetime.combine(date_obj, datetime.max.time()))
    return Q(visit_time__range=(start, end))


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def dashboard_stats(request):
    """GET /dashboard-stats/ - returns today's stats for both owner and staff."""
    user = request.user
    from .field_history import visible_staff_ids
    close_stale_shifts(visible_staff_ids(user))
    today = timezone.localdate()

    if user.role == 'owner' or user.is_supervisor:
        if user.role == 'owner':
            staff_qs = User.objects.filter(role='staff', is_active=True)
        else:
            staff_qs = User.objects.filter(supervisor=user, is_active=True)

        staff_ids = list(staff_qs.values_list('id', flat=True))
        # For supervisor: include self in team counts
        team_ids = staff_ids + [user.id] if user.is_supervisor and user.role != 'owner' else staff_ids

        present = PunchSession.objects.filter(date=today, staff_id__in=team_ids).values('staff_id').distinct().count()
        total_visits = DoctorVisit.objects.filter(_today_visit_filter(today)).filter(
            Q(staff_id__in=team_ids) | Q(abm_supervisor_id__in=team_ids)).count()
        active_now = PunchSession.objects.filter(staff_id__in=team_ids, punch_out_time__isnull=True).count()
        sample_pending = SampleRequest.objects.filter(status='pending').count() if user.role == 'owner' else SampleRequest.objects.filter(staff_id__in=team_ids, status='pending').count()

        # Supervisor alerts use the same personal portfolio as My Doctors.
        if user.role == 'owner':
            overdue_doc_filter = Q(effective_is_active=True)
        else:
            overdue_doc_filter = Q(effective_is_active=True) & (
                Q(created_by=user) | Q(created_by_id__in=handed_over_staff_ids(user)) |
                participant_doctor_filter(user.pk))

        overdue_doctors = doctor_recency(
            with_doctor_status(Doctor.objects.all(), user.pk if not user.is_owner else None).filter(overdue_doc_filter), user if not user.is_owner else None
        ).filter(
            due_filter(today)
        ).count()

        # Supervisors among field staff (is_supervisor=True within the staff pool)
        supervisor_staff = User.objects.filter(
            id__in=staff_ids, is_supervisor=True
        ).values('id', 'first_name', 'last_name', 'designation', 'phone')
        supervisors_data = []
        for s in supervisor_staff:
            subordinate_count = User.objects.filter(supervisor_id=s['id']).count()
            supervisors_data.append({
                'id': s['id'],
                'name': f"{s['first_name']} {s['last_name']}".strip(),
                'designation': s['designation'] or 'Supervisor',
                'phone': s['phone'] or '',
                'subordinates': subordinate_count,
            })

        data = {
            'role': 'owner' if user.role == 'owner' else 'supervisor',
            'total_staff': len(team_ids),
            'present_today': present,
            'active_now': active_now,
            'total_visits': total_visits,
            'sample_pending': sample_pending,
            'overdue_doctors': overdue_doctors,
            'supervisors': supervisors_data,
        }

        # For supervisor: also include personal stats
        if user.is_supervisor and user.role != 'owner':
            my_visits = DoctorVisit.objects.filter(_today_visit_filter(today), participant_filter(user.pk)).count()
            my_session = PunchSession.objects.filter(staff=user, punch_out_time__isnull=True).first() or PunchSession.objects.filter(staff=user, date=today).first()
            data['my_visits_today'] = my_visits
            data['is_punched_in'] = my_session is not None and my_session.punch_out_time is None
            # supervisor info
            if user.supervisor:
                sv = user.supervisor
                data['my_supervisor'] = {
                    'id': sv.id,
                    'name': sv.get_full_name(),
                    'designation': sv.designation or 'Supervisor',
                    'phone': sv.phone or '',
                }

        return Response(data)
    else:
        # Staff view
        my_visits = DoctorVisit.objects.filter(_today_visit_filter(today), staff=user).count()
        my_session = PunchSession.objects.filter(staff=user, punch_out_time__isnull=True).first() or PunchSession.objects.filter(staff=user, date=today).first()
        is_punched = my_session is not None and my_session.punch_out_time is None
        my_samples_pending = SampleRequest.objects.filter(staff=user, status='pending').count()
        my_samples_approved = SampleRequest.objects.filter(staff=user, status='approved').count()

        # Doctors I haven't visited in 15+ days (including active handovers)
        handover_sources = list(handed_over_staff_ids(user))
        staff_doc_filter = Q(created_by=user)
        if handover_sources:
            staff_doc_filter |= Q(created_by_id__in=handover_sources)

        my_overdue = doctor_recency(with_doctor_status(Doctor.objects.filter(
            staff_doc_filter), user.pk).filter(effective_is_active=True), user).filter(
            due_filter(today)
        ).count()

        # My supervisor details
        my_supervisor = None
        if user.supervisor:
            sv = user.supervisor
            my_supervisor = {
                'id': sv.id,
                'name': sv.get_full_name(),
                'designation': sv.designation or 'Supervisor',
                'phone': sv.phone or '',
            }

        # Fellow field staff who are supervisors (peer supervisors in same team)
        # i.e. others under the same supervisor who have is_supervisor=True
        peer_supervisors = []
        if user.supervisor:
            peers = User.objects.filter(
                supervisor=user.supervisor, is_supervisor=True
            ).exclude(id=user.id).values('id', 'first_name', 'last_name', 'designation')
            peer_supervisors = [
                {
                    'id': p['id'],
                    'name': f"{p['first_name']} {p['last_name']}".strip(),
                    'designation': p['designation'] or 'Supervisor',
                }
                for p in peers
            ]

        return Response({
            'role': 'staff',
            'visits_today': my_visits,
            'is_punched_in': is_punched,
            'samples_pending': my_samples_pending,
            'samples_approved': my_samples_approved,
            'overdue_doctors': my_overdue,
            'my_supervisor': my_supervisor,
            'peer_supervisors': peer_supervisors,
        })


# ─── DOCTOR NOT-VISITED ALERTS ──────────────────────────────────────────────

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def overdue_doctors_list(request):
    """GET /overdue-doctors/ - doctors not visited in 15+ days grouped by recency."""
    user = request.user
    today = timezone.localdate()
    staff_id = request.query_params.get('staff_id')
    recency_user = user if not user.is_owner else None

    if user.role == 'owner':
        if staff_id:
            try:
                target_user = User.objects.get(pk=staff_id)
                recency_user = target_user
                sources = list(handed_over_staff_ids(target_user))
                doctor_qs = Doctor.objects.filter(
                    Q(created_by_id=staff_id) | Q(created_by_id__in=sources)
                )
            except (User.DoesNotExist, ValueError):
                doctor_qs = Doctor.objects.filter(created_by_id=staff_id)
        else:
            doctor_qs = Doctor.objects.all()
    elif user.is_supervisor:
        sub_ids = list(user.subordinates.values_list('id', flat=True)) + [user.id]
        if staff_id:
            try:
                staff_id_int = int(staff_id)
            except ValueError:
                return Response({'detail': 'Invalid staff ID.'}, status=status.HTTP_400_BAD_REQUEST)
            if staff_id_int in sub_ids:
                try:
                    target_user = User.objects.get(pk=staff_id_int)
                    recency_user = target_user
                    sources = list(handed_over_staff_ids(target_user))
                    doctor_qs = Doctor.objects.filter(
                        Q(created_by_id=staff_id_int) | Q(created_by_id__in=sources)
                    )
                except User.DoesNotExist:
                    doctor_qs = Doctor.objects.filter(created_by_id=staff_id_int)
            else:
                return Response({'detail': 'Not authorized to filter by this staff.'}, status=status.HTTP_403_FORBIDDEN)
        else:
            # No filter means the supervisor's My Doctors portfolio, not their
            # entire team's doctors. Explicit authorized staff filters remain
            # available for staff management and owner reports.
            doctor_qs = Doctor.objects.filter(
                Q(created_by=user) | Q(created_by_id__in=handed_over_staff_ids(user)))
    else:
        sources = list(handed_over_staff_ids(user))
        doctor_qs = Doctor.objects.filter(
            Q(created_by=user) | Q(created_by_id__in=sources)
        )

    if recency_user and recency_user.is_supervisor:
        doctor_qs = Doctor.objects.filter(
            Q(pk__in=doctor_qs.values('pk')) | participant_doctor_filter(recency_user.pk))
    doctor_qs = with_doctor_status(doctor_qs, recency_user.pk if recency_user else None).filter(effective_is_active=True)
    doctors = doctor_recency(doctor_qs.select_related('hospital', 'created_by'),
                             recency_user, include_count=True).order_by('last_visit_date')

    groups = {
        '15_30': [],
        '30_60': [],
        'over_60': [],
        'never': [],
    }

    for doc in doctors:
        if doc.last_visit_date is None:
            days = 999
        else:
            days = (today - timezone.localdate(doc.last_visit_date)).days

        if days < 15:
            continue  # not overdue

        entry = {
            'id': doc.id,
            'name': doc.name,
            'hospital': doc.hospital.name if doc.hospital else None,
            'specialization': doc.specialization,
            'visit_count': doc.visit_count,
            'last_visit': doc.last_visit_date,
            'days_since': days if days != 999 else None,
            'created_by': doc.created_by_id,
            'created_by_name': doc.created_by.get_full_name() if doc.created_by else None,
        }

        if days == 999:
            groups['never'].append(entry)
        elif days <= 30:
            groups['15_30'].append(entry)
        elif days <= 60:
            groups['30_60'].append(entry)
        else:
            groups['over_60'].append(entry)

    total = sum(len(v) for v in groups.values())
    return Response({
        'total': total,
        'total_overdue': total,
        'groups': groups,
    })


# ─── SUPERVISOR DASHBOARD ────────────────────────────────────────────────────

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def supervisor_dashboard(request):
    """Supervisor/Owner dashboard data."""
    user = request.user
    if user.role != 'owner' and not user.is_supervisor:
        return Response({'detail': 'Not authorized.'}, status=status.HTTP_403_FORBIDDEN)

    if user.role == 'owner':
        subordinates = User.objects.filter(role='staff', is_active=True)
    else:
        subordinates = User.objects.filter(supervisor=user, is_active=True)

    today = timezone.localdate()
    close_stale_shifts(subordinates.values_list('id', flat=True))
    staff_data = []
    for staff_member in subordinates:
        session = PunchSession.objects.filter(staff=staff_member, punch_out_time__isnull=True).first() or PunchSession.objects.filter(staff=staff_member, date=today).first()
        visits_today = DoctorVisit.objects.filter(_today_visit_filter(today), participant_filter(staff_member.pk)).count()
        staff_data.append({
            'staff': UserSerializer(staff_member).data,
            'is_punched_in': session is not None and session.punch_out_time is None,
            'is_closed': session.is_closed if session else False,
            'visits_today': visits_today,
            'session': PunchSessionSerializer(session).data if session else None,
        })

    return Response({
        'date': today.isoformat(),
        'staff_count': subordinates.count(),
        'staff': staff_data,
    })


# ─── HELPERS ─────────────────────────────────────────────────────────────────

def _can_view_staff(user, staff_id):
    """Check if user can view another staff member's data."""
    if user.role == 'owner':
        return True
    if user.id == int(staff_id):
        return True
    if user.is_supervisor:
        return user.subordinates.filter(id=staff_id).exists()
    return False


def _create_day_before_holiday_notifications():
    """Create one-time holiday reminders for tomorrow if enabled by owner.
    Uses select_for_update inside a transaction to prevent duplicate
    notifications when multiple users hit the endpoint concurrently."""
    from django.db import transaction
    tomorrow = timezone.localdate() + timedelta(days=1)
    try:
        with transaction.atomic():
            holidays = GovtHoliday.objects.select_for_update().filter(
                holiday_date=tomorrow,
                notify_day_before=True,
                notification_sent=False,
            )

            for holiday in holidays:
                ProductNotification.objects.create(
                    product=None,
                    product_name=holiday.name,
                    notification_type='holiday_alert',
                    message=(
                        f"Tomorrow ({holiday.holiday_date.strftime('%d %b %Y')}) is a government holiday: "
                        f"{holiday.name}."
                    ),
                )
                holiday.notification_sent = True
                holiday.save(update_fields=['notification_sent'])
    except Exception:
        # Don't let holiday notification failures break the notification list API
        pass


# ─── LIVE STAFF LOCATIONS ────────────────────────────────────────────────────

def _resolve_session_live_location(session):
    """Build one live-map entry for a PunchSession, keeping punch-out coordinates when exited."""
    last_logs = list(LocationLog.objects.filter(punch_session=session).order_by('-timestamp', '-id')[:2])
    last_log = last_logs[0] if last_logs else None
    is_active = session.punch_out_time is None

    activity_type = 'idle'
    if is_active and len(last_logs) == 2:
        l1, l2 = last_logs[0], last_logs[1]  # l1 is newest, l2 is older
        time_diff = (l1.timestamp - l2.timestamp).total_seconds()
        if 0 < time_diff < 1800:  # less than 30 mins between logs
            dist = _haversine_km(l1.latitude, l1.longitude, l2.latitude, l2.longitude)
            speed_kmh = (dist / time_diff) * 3600
            if speed_kmh > 7.0:
                activity_type = 'drive'
            elif speed_kmh >= 0.5:
                activity_type = 'walk'

    lat = lng = ts = None
    if not is_active and session.end_latitude is not None and session.end_longitude is not None:
        # Punched-out staff stay anchored to their explicit punch-out coordinates.
        lat, lng = session.end_latitude, session.end_longitude
        ts = session.punch_out_time
    elif last_log is not None:
        lat, lng = last_log.latitude, last_log.longitude
        ts = last_log.timestamp
    else:
        visit_loc = (
            DoctorVisit.objects.filter(
                punch_session=session, latitude__isnull=False, longitude__isnull=False
            )
            .order_by('-visit_time', '-id')
            .first()
        )
        if visit_loc is not None:
            lat, lng = visit_loc.latitude, visit_loc.longitude
            ts = visit_loc.visit_time
        elif session.start_latitude is not None and session.start_longitude is not None:
            lat, lng = session.start_latitude, session.start_longitude
            ts = session.punch_in_time
        elif not is_active and session.end_latitude is not None and session.end_longitude is not None:
            lat, lng = session.end_latitude, session.end_longitude
            ts = session.punch_out_time or session.punch_in_time
        else:
            return None

    visits_count = DoctorVisit.objects.filter(punch_session=session).count()

    latest_battery_log = next((log for log in last_logs if log.battery_level is not None), None)
    if not latest_battery_log:
        latest_battery_log = LocationLog.objects.filter(
            punch_session=session, battery_level__isnull=False
        ).order_by('-timestamp', '-id').first()
    battery = latest_battery_log.battery_level if latest_battery_log else session.battery_level

    return {
        'staff_id': session.staff.id,
        'staff_name': session.staff.get_full_name(),
        'latitude': lat,
        'longitude': lng,
        'timestamp': ts or session.punch_out_time or session.punch_in_time,
        'visits_today': visits_count,
        'is_active': is_active,
        'device_brand': session.device_brand or '',
        'device_model': session.device_model or '',
        'battery_level': battery,
        'activity_type': activity_type,
    }


def build_live_staff_locations(user):
    """Build live-map entries for owner/supervisor, falling back to last out locations when all exited."""
    if user.role != 'owner' and not user.is_supervisor:
        return []

    today = timezone.localdate()
    close_stale_shifts(visible_staff_ids(user))

    if user.role == 'owner':
        base_sessions = PunchSession.objects.all()
    else:
        sub_ids = list(user.subordinates.values_list('id', flat=True))
        base_sessions = PunchSession.objects.filter(staff_id__in=sub_ids)

    today_sessions = base_sessions.filter(Q(date=today) | Q(punch_out_time__isnull=True)).select_related('staff')
    result = []
    for session in today_sessions:
        item = _resolve_session_live_location(session)
        if item is not None:
            result.append(item)

    if not result:
        # When no active/today session has coordinates (all staff exited), retain each staff's last out location.
        has_logs = LocationLog.objects.filter(punch_session=OuterRef('pk'))
        has_visit_coords = DoctorVisit.objects.filter(
            punch_session=OuterRef('pk'), latitude__isnull=False, longitude__isnull=False
        )
        fallback_qs = (
            base_sessions.filter(staff__is_active=True, punch_out_time__isnull=False)
            .filter(
                Q(end_latitude__isnull=False, end_longitude__isnull=False)
                | Q(start_latitude__isnull=False, start_longitude__isnull=False)
                | Exists(has_logs)
                | Exists(has_visit_coords)
            )
            .select_related('staff')
            .order_by('-date', '-punch_in_time', '-id')
        )
        target_staff_count = fallback_qs.values('staff_id').distinct().count()
        seen_staff_ids = set()
        for session in fallback_qs:
            if session.staff_id in seen_staff_ids:
                continue
            item = _resolve_session_live_location(session)
            if item is not None:
                seen_staff_ids.add(session.staff_id)
                result.append(item)
                if len(seen_staff_ids) >= target_staff_count:
                    break

    return result


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def live_staff_locations(request):
    """GET /live-locations/ - owner sees all staff today or last out locations when all exited."""
    user = request.user
    if user.role != 'owner' and not user.is_supervisor:
        return Response({'detail': 'Not authorized.'}, status=status.HTTP_403_FORBIDDEN)

    return Response(LiveStaffLocationSerializer(build_live_staff_locations(user), many=True).data)


# ─── ATTENDANCE ───────────────────────────────────────────────────────────────

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def attendance_list(request):
    """List attendance by date, calendar month, or a staff salary cycle."""
    user = request.user
    staff_id = request.query_params.get('staff_id')
    month = request.query_params.get('month')
    year = request.query_params.get('year')
    date_str = request.query_params.get('date')
    use_salary_cycle = request.query_params.get('salary_cycle') in ('true', '1')
    period_start = None
    period_end = None

    qs = Attendance.objects.select_related('staff', 'approved_by')
    if user.role == 'owner':
        pass  # see all
    elif user.is_supervisor:
        sub_ids = list(user.subordinates.values_list('id', flat=True)) + [user.id]
        qs = qs.filter(staff_id__in=sub_ids)
    else:
        qs = qs.filter(staff=user)

    if staff_id:
        qs = qs.filter(staff_id=staff_id)
    if date_str:
        qs = qs.filter(date=date_str)
    elif use_salary_cycle and month and year:
        target_staff = user
        if staff_id:
            target_staff = get_object_or_404(User, pk=staff_id, role='staff')
            if user.role != 'owner' and target_staff.pk != user.pk:
                if not user.is_supervisor or target_staff.supervisor_id != user.pk:
                    return Response({'detail': 'Not authorized for this staff member.'}, status=status.HTTP_403_FORBIDDEN)
        period_start, period_end = _salary_period(target_staff, int(month), int(year))
        qs = qs.filter(date__range=(period_start, period_end))
    else:
        if month:
            qs = qs.filter(date__month=int(month))
        if year:
            qs = qs.filter(date__year=int(year))

    records = AttendanceSerializer(qs, many=True).data

    # Calculate summary stats
    summary = {}
    if date_str:
        present = sum(1 for r in records if r.get('attendance_type') == 'present' and r.get('status') == 'approved')
        absent = sum(1 for r in records if r.get('attendance_type') == 'absent')
        leaves = sum(1 for r in records if r.get('attendance_type') == 'leave')
        holidays = sum(1 for r in records if r.get('attendance_type') == 'holiday')
        half_days = sum(1 for r in records if r.get('attendance_type') == 'half_day')
        pending = sum(1 for r in records if r.get('status') == 'pending')
        total_hours = sum(float(r.get('total_hours', 0)) for r in records if r.get('status') == 'approved')

        summary = {
            'present': present,
            'absent': absent,
            'leaves': leaves,
            'holidays': holidays,
            'half_days': half_days,
            'pending': pending,
            'total_hours': round(total_hours, 1),
        }
    elif month and year:
        m, y = int(month), int(year)
        import calendar as cal_mod
        range_start = period_start or date(y, m, 1)
        range_end = period_end or date(y, m, cal_mod.monthrange(y, m)[1])
        total_days_in_month = (range_end - range_start).days + 1

        weekends = sum(
            1 for offset in range(total_days_in_month)
            if (range_start + timedelta(days=offset)).weekday() == 6
        )

        present = sum(1 for r in records if r.get('attendance_type') == 'present' and r.get('status') == 'approved')
        absent = sum(1 for r in records if r.get('attendance_type') == 'absent')
        leaves = sum(1 for r in records if r.get('attendance_type') == 'leave')
        holidays = sum(1 for r in records if r.get('attendance_type') == 'holiday')
        half_days = sum(1 for r in records if r.get('attendance_type') == 'half_day')
        pending = sum(1 for r in records if r.get('status') == 'pending')
        total_hours = sum(float(r.get('total_hours', 0)) for r in records if r.get('status') == 'approved')

        # Working days = total days - weekends - holidays
        working_days = total_days_in_month - weekends - holidays

        summary = {
            'total_days': total_days_in_month,
            'working_days': working_days,
            'weekends': weekends,
            'present': present,
            'absent': absent,
            'leaves': leaves,
            'holidays': holidays,
            'half_days': half_days,
            'pending': pending,
            'total_hours': round(total_hours, 1),
            'period_start': range_start.isoformat(),
            'period_end': range_end.isoformat(),
            'is_salary_cycle': period_start is not None,
        }

    return Response({'records': records, 'summary': summary})


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def attendance_action(request, pk):
    """POST /attendance/{id}/action/ - owner/supervisor approve/reject attendance. Body: {action: 'approved'|'rejected', remarks: ''}"""
    if request.user.role != 'owner' and not request.user.is_supervisor:
        return Response({'detail': 'Only owners or supervisors can approve/reject.'}, status=status.HTTP_403_FORBIDDEN)

    att = get_object_or_404(Attendance, pk=pk)
    if request.user.role != 'owner':
        if att.staff_id == request.user.pk:
            return Response({'detail': 'You cannot approve or reject your own attendance.'}, status=status.HTTP_403_FORBIDDEN)
        if not request.user.subordinates.filter(pk=att.staff_id).exists():
            return Response({'detail': 'You can only manage attendance for your subordinates.'}, status=status.HTTP_403_FORBIDDEN)
    action_val = request.data.get('action')
    if action_val not in ('approved', 'rejected'):
        return Response({'detail': 'Action must be approved or rejected.'}, status=status.HTTP_400_BAD_REQUEST)

    att.status = action_val
    att.approved_by = request.user
    att.remarks = request.data.get('remarks', '')
    att.save()
    return Response(AttendanceSerializer(att).data)


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def attendance_mark(request):
    """POST /attendance/mark/ - Owner or supervisor marks attendance manually.
    Body: { staff_id, date, attendance_type: 'absent'|'leave'|'holiday'|'half_day'|'present',
            punch_in_time?, punch_out_time?, remarks? }
    For type='present' with custom times, creates a PunchSession + Attendance.
    Supervisors can only mark attendance for their direct subordinates.
    """
    user = request.user
    if user.role != 'owner' and not user.is_supervisor:
        return Response({'detail': 'Only owners or supervisors.'}, status=status.HTTP_403_FORBIDDEN)

    staff_id = request.data.get('staff_id')
    date_str = request.data.get('date')
    att_type = request.data.get('attendance_type', 'absent')
    remarks = request.data.get('remarks', '')

    if not staff_id or not date_str:
        return Response({'detail': 'staff_id and date are required.'}, status=status.HTTP_400_BAD_REQUEST)

    try:
        target_date = datetime.strptime(date_str, '%Y-%m-%d').date()
    except ValueError:
        return Response({'detail': 'Invalid date. Use YYYY-MM-DD.'}, status=status.HTTP_400_BAD_REQUEST)

    staff = get_object_or_404(User, pk=staff_id)

    # Supervisors can only mark attendance for their direct subordinates
    if user.is_supervisor and user.role != 'owner':
        if not user.subordinates.filter(pk=staff.pk).exists():
            return Response({'detail': 'You can only mark attendance for your subordinates.'},
                            status=status.HTTP_403_FORBIDDEN)

    if att_type in ('present', 'half_day'):
        # Owner can set custom punch times for present/half-day.
        punch_in_str = request.data.get('punch_in_time')
        punch_out_str = request.data.get('punch_out_time')
        if not punch_in_str:
            return Response({'detail': 'punch_in_time is required for present/half_day type.'},
                            status=status.HTTP_400_BAD_REQUEST)

        # Parse punch-in — accept both "HH:MM:SS" (time only) and full datetime
        def parse_punch_time(s, target_date):
            try:
                # Try full ISO datetime first
                dt = datetime.fromisoformat(s)
            except (ValueError, TypeError):
                try:
                    # Try time-only "HH:MM:SS" or "HH:MM"
                    t = datetime.strptime(s.strip(), '%H:%M:%S' if s.count(':') == 2 else '%H:%M').time()
                    dt = datetime.combine(target_date, t)
                except (ValueError, TypeError):
                    return None
            if timezone.is_naive(dt):
                dt = timezone.make_aware(dt)
            return dt

        punch_in_dt = parse_punch_time(punch_in_str, target_date)
        if punch_in_dt is None:
            return Response({'detail': 'Invalid punch_in_time format. Use HH:MM or YYYY-MM-DDTHH:MM:SS.'},
                            status=status.HTTP_400_BAD_REQUEST)

        punch_out_dt = None
        total_hours = Decimal('0')
        if punch_out_str:
            punch_out_dt = parse_punch_time(punch_out_str, target_date)
            if punch_out_dt is None:
                return Response({'detail': 'Invalid punch_out_time format.'},
                                status=status.HTTP_400_BAD_REQUEST)
            if punch_out_dt < punch_in_dt:
                return Response({'detail': 'punch_out_time cannot be earlier than punch_in_time.'},
                                status=status.HTTP_400_BAD_REQUEST)
            diff = punch_out_dt - punch_in_dt
            total_hours = Decimal(str(round(diff.total_seconds() / 3600, 2)))

        # Create or update PunchSession
        session, _ = PunchSession.objects.update_or_create(
            staff=staff, date=target_date,
            defaults={
                'punch_in_time': punch_in_dt,
                'punch_out_time': punch_out_dt,
                'is_closed': punch_out_dt is not None,
            },
        )
        Attendance.objects.update_or_create(
            staff=staff, date=target_date,
            defaults={
                'punch_session': session,
                'punch_in_time': punch_in_dt,
                'punch_out_time': punch_out_dt,
                'total_hours': total_hours,
                'attendance_type': att_type,
                'status': 'approved',
                'approved_by': request.user,
                'remarks': remarks or 'Manually punched by owner',
            },
        )
    else:
        # absent / leave / holiday / weekend — no punch session needed
        Attendance.objects.update_or_create(
            staff=staff, date=target_date,
            defaults={
                'punch_session': None,
                'punch_in_time': None,
                'punch_out_time': None,
                'attendance_type': att_type,
                'total_hours': Decimal('0'),
                'status': 'approved',
                'approved_by': request.user,
                'remarks': remarks or f'Marked as {att_type} by owner',
            },
        )

    att = Attendance.objects.get(staff=staff, date=target_date)
    return Response(AttendanceSerializer(att).data, status=status.HTTP_201_CREATED)


@api_view(['GET', 'POST'])
@permission_classes([permissions.IsAuthenticated])
def govt_holiday_list_create(request):
    """GET/POST /govt-holidays/ - owner manages government holidays by month."""
    if request.method == 'GET':
        qs = GovtHoliday.objects.all().order_by('holiday_date')
        month = request.query_params.get('month')
        year = request.query_params.get('year')
        if month:
            qs = qs.filter(holiday_date__month=int(month))
        if year:
            qs = qs.filter(holiday_date__year=int(year))
        return Response(GovtHolidaySerializer(qs, many=True).data)

    if request.user.role != 'owner':
        return Response({'detail': 'Only owners can add government holidays.'}, status=status.HTTP_403_FORBIDDEN)

    serializer = GovtHolidaySerializer(data=request.data)
    serializer.is_valid(raise_exception=True)
    holiday = serializer.save(created_by=request.user, notification_sent=False)

    # Mark the holiday in attendance for all staff without overriding punched/working days.
    staff_qs = User.objects.filter(role='staff')
    for staff in staff_qs:
        existing = Attendance.objects.filter(staff=staff, date=holiday.holiday_date).first()
        if existing:
            if existing.punch_in_time or existing.punch_out_time or existing.attendance_type in ('present', 'half_day'):
                continue
            existing.attendance_type = 'holiday'
            existing.total_hours = Decimal('0')
            existing.status = 'approved'
            if not existing.remarks:
                existing.remarks = f"Government holiday: {holiday.name}"
            existing.save(update_fields=['attendance_type', 'total_hours', 'status', 'remarks'])
        else:
            Attendance.objects.create(
                staff=staff,
                date=holiday.holiday_date,
                attendance_type='holiday',
                status='approved',
                total_hours=Decimal('0'),
                remarks=f"Government holiday: {holiday.name}",
            )

    return Response(GovtHolidaySerializer(holiday).data, status=status.HTTP_201_CREATED)


@api_view(['DELETE'])
@permission_classes([permissions.IsAuthenticated])
def govt_holiday_delete(request, pk):
    """DELETE /govt-holidays/{id}/ - owner removes a configured holiday."""
    if request.user.role != 'owner':
        return Response({'detail': 'Only owners can delete government holidays.'}, status=status.HTTP_403_FORBIDDEN)

    holiday = get_object_or_404(GovtHoliday, pk=pk)
    holiday.delete()
    return Response(status=status.HTTP_204_NO_CONTENT)


# ─── EXPENSE CATEGORIES ──────────────────────────────────────────────────────

class ExpenseCategoryViewSet(viewsets.ModelViewSet):
    queryset = ExpenseCategory.objects.filter(is_active=True)
    serializer_class = ExpenseCategorySerializer
    permission_classes = [IsOwnerOrReadOnly]


# ─── EXPENSE CLAIMS ──────────────────────────────────────────────────────────

def _filter_expense_claims(request, qs, *, apply_status=True):
    """Apply user scope, status, staff, date/month/year, and category filters."""
    user = request.user
    if user.role != 'owner':
        qs = qs.filter(staff=user)

    if apply_status:
        status_filter = request.query_params.get('status')
        if status_filter and status_filter != 'all':
            if status_filter not in ('pending', 'approved', 'rejected'):
                return None, None, Response({'detail': 'Invalid expense status.'}, status=400)
            qs = qs.filter(status=status_filter)

    staff_id = request.query_params.get('staff_id')
    if staff_id:
        try:
            qs = qs.filter(staff_id=int(staff_id))
        except (ValueError, TypeError):
            return None, None, Response({'detail': 'Invalid staff filter.'}, status=400)

    date_param = request.query_params.get('date')
    if date_param:
        try:
            qs = qs.filter(date=datetime.strptime(date_param, '%Y-%m-%d').date())
        except ValueError:
            return None, None, Response({'detail': 'Invalid expense date.'}, status=400)

    for param, lookup in (('date_from', 'date__gte'), ('date_to', 'date__lte')):
        raw = request.query_params.get(param)
        if raw:
            try:
                qs = qs.filter(**{lookup: datetime.strptime(raw, '%Y-%m-%d').date()})
            except ValueError:
                return None, None, Response({'detail': 'Invalid expense date range.'}, status=400)

    try:
        for key, maximum in (('month', 12), ('year', 9999)):
            value = request.query_params.get(key)
            if value:
                number = int(value)
                if not 1 <= number <= maximum:
                    raise ValueError()
                qs = qs.filter(**{'date__' + key: number})
    except (ValueError, TypeError):
        return None, None, Response({'detail': 'Invalid expense month or year.'}, status=400)

    cat_id = None
    cat_param = request.query_params.get('category_id')
    if cat_param:
        try:
            cat_id = int(cat_param)
        except (ValueError, TypeError):
            return None, None, Response({'detail': 'Invalid expense category.'}, status=400)
        qs = qs.filter(items__category_id=cat_id).distinct()

    return qs, cat_id, None


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def expense_claim_list(request):
    """Personal expense area: only owners can list other staff's claims."""
    qs = ExpenseClaim.objects.select_related('staff').prefetch_related('items__category')
    qs, _, err = _filter_expense_claims(request, qs, apply_status=True)
    if err is not None:
        return err

    # Pending claims require action, so keep them above completed claims
    # regardless of claim date. Within each group, show newest claims first.
    status_priority = Case(
        When(status='pending', then=Value(0)),
        default=Value(1),
        output_field=IntegerField(),
    )
    qs = qs.order_by(status_priority, '-date', '-created_at', '-id')
    return Response(ExpenseClaimSerializer(qs, many=True).data)


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def expense_claim_create(request):
    """Staff creates an expense claim with items."""
    serializer = ExpenseClaimCreateSerializer(data=request.data)
    serializer.is_valid(raise_exception=True)

    claim = ExpenseClaim.objects.create(
        staff=request.user,
        date=serializer.validated_data['date'],
        remarks=serializer.validated_data.get('remarks', ''),
    )

    total = Decimal('0')
    for item_data in serializer.validated_data['items']:
        category = get_object_or_404(ExpenseCategory, pk=item_data['category_id'])
        qty = Decimal(str(item_data.get('quantity', 1)))
        desc = item_data.get('description', '')

        # Calculate amount based on category type
        if category.calculation_type == 'fixed':
            amount = category.rate
        elif category.calculation_type == 'per_km':
            amount = category.rate * qty
        elif category.calculation_type == 'per_visit':
            amount = category.rate * qty
        else:  # receipt
            amount = Decimal(str(item_data.get('amount', 0)))

        if category.max_amount > 0:
            amount = min(amount, category.max_amount)

        ExpenseItem.objects.create(
            claim=claim,
            category=category,
            description=desc,
            quantity=qty,
            calculated_amount=amount,
        )
        total += amount

    claim.total_amount = total
    claim.save()

    return Response(
        ExpenseClaimSerializer(
            ExpenseClaim.objects.prefetch_related('items__category').get(pk=claim.pk)
        ).data,
        status=status.HTTP_201_CREATED,
    )


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def expense_claim_detail(request, pk):
    """GET /expense-claims/{id}/"""
    claim = get_object_or_404(
        ExpenseClaim.objects.prefetch_related('items__category'),
        pk=pk,
    )
    if request.user.role != 'owner' and claim.staff != request.user:
        return Response({'detail': 'Not authorized.'}, status=status.HTTP_403_FORBIDDEN)
    return Response(ExpenseClaimSerializer(claim).data)


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def expense_claim_action(request, pk):
    """POST /expense-claims/{id}/action/ - owner approve/reject."""
    if request.user.role != 'owner':
        return Response({'detail': 'Only owners.'}, status=status.HTTP_403_FORBIDDEN)

    claim = get_object_or_404(ExpenseClaim.objects.prefetch_related('items__category'), pk=pk)
    action_val = request.data.get('action')
    if action_val not in ('approved', 'rejected'):
        return Response({'detail': 'Action must be approved or rejected.'}, status=status.HTTP_400_BAD_REQUEST)

    claim.status = action_val
    claim.approved_by = request.user
    claim.remarks = request.data.get('remarks', '')
    claim.save()
    return Response(ExpenseClaimSerializer(claim).data)


@api_view(['PUT','PATCH'])
@permission_classes([permissions.IsAuthenticated])
def expense_claim_update(request, pk):
    """PUT/PATCH /expense-claims/{id}/update/ - staff edits their own pending claim."""
    claim = get_object_or_404(
        ExpenseClaim.objects.prefetch_related('items__category'), pk=pk
    )
    if claim.staff != request.user:
        return Response({'detail': 'Not authorized.'}, status=status.HTTP_403_FORBIDDEN)
    if claim.status != 'pending':
        return Response({'detail': 'Only pending claims can be edited.'}, status=status.HTTP_400_BAD_REQUEST)

    serializer = ExpenseClaimCreateSerializer(data=request.data)
    serializer.is_valid(raise_exception=True)

    claim.date = serializer.validated_data['date']
    claim.remarks = serializer.validated_data.get('remarks', '')
    claim.save()

    # Replace all items
    claim.items.all().delete()
    total = Decimal('0')
    for item_data in serializer.validated_data['items']:
        category = get_object_or_404(ExpenseCategory, pk=item_data['category_id'])
        qty = Decimal(str(item_data.get('quantity', 1)))
        desc = item_data.get('description', '')
        if category.calculation_type == 'fixed':
            amount = category.rate
        elif category.calculation_type in ('per_km', 'per_visit'):
            amount = category.rate * qty
        else:
            amount = Decimal(str(item_data.get('amount', 0)))
        if category.max_amount > 0:
            amount = min(amount, category.max_amount)
        ExpenseItem.objects.create(
            claim=claim, category=category, description=desc,
            quantity=qty, calculated_amount=amount,
        )
        total += amount

    claim.total_amount = total
    claim.save()
    return Response(
        ExpenseClaimSerializer(
            ExpenseClaim.objects.prefetch_related('items__category').get(pk=claim.pk)
        ).data
    )


# ─── SALARY ──────────────────────────────────────────────────────────────────

@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def calculate_salary(request):
    """POST /salary/calculate/ - calculate monthly salary for a staff. Body: {staff_id, month, year, working_days, deductions}"""
    if request.user.role != 'owner':
        return Response({'detail': 'Only owners.'}, status=status.HTTP_403_FORBIDDEN)

    staff_id = request.data.get('staff_id')
    month = int(request.data.get('month'))
    year = int(request.data.get('year'))
    deductions = Decimal(str(request.data.get('deductions', 0)))

    staff = get_object_or_404(User, pk=staff_id)
    period_start, period_end = _salary_period(staff, month, year)
    working_days = int(request.data.get('working_days') or _working_days_in_period(period_start, period_end))

    # Allow passing custom present_days from client, else calculate it
    if 'present_days' in request.data:
        present_days = Decimal(str(request.data.get('present_days')))
        total_hours = Decimal('0')
    else:
        # Calculate actual present days from logic (including present, holiday, leave)
        att = Attendance.objects.filter(staff=staff, date__range=(period_start, period_end))
        present_count = att.filter(attendance_type='present').count()
        paid_leave_count = att.filter(attendance_type__in=['holiday', 'leave']).count()
        half_count = att.filter(attendance_type='half_day').count()
        present_days = Decimal(str(present_count)) + Decimal(str(paid_leave_count)) + (Decimal('0.5') * Decimal(str(half_count)))
        total_hours = att.aggregate(s=Sum('total_hours'))['s'] or Decimal('0')

    # Calculate salary
    base = staff.base_salary
    if working_days > 0:
        per_day = base / Decimal(str(working_days))
        calculated = per_day * Decimal(str(present_days))
    else:
        calculated = Decimal('0')

    # Salary is fully independent of expense claims.
    total_expenses = Decimal('0')

    net = calculated - deductions

    salary, _ = MonthlySalary.objects.update_or_create(
        staff=staff, month=month, year=year,
        defaults={
            'working_days': working_days,
            'period_start': period_start,
            'period_end': period_end,
            'present_days': present_days,
            'total_hours': total_hours,
            'base_salary': base,
            'calculated_salary': calculated,
            'total_expenses': total_expenses,
            'deductions': deductions,
            'net_salary': net,
            'status': 'draft',
        },
    )
    return Response(MonthlySalarySerializer(salary).data)


import calendar

def _clamped_date(year, month, day):
    return date(year, month, min(day, calendar.monthrange(year, month)[1]))


def _salary_period(staff, month, year):
    """Return the inclusive cycle beginning in the selected month/year."""
    start_day = staff.salary_cycle_start_day or 1
    period_start = _clamped_date(year, month, start_day)
    next_month = 1 if month == 12 else month + 1
    next_year = year + 1 if month == 12 else year
    period_end = _clamped_date(next_year, next_month, start_day) - timedelta(days=1)
    return period_start, period_end


def _working_days_in_period(period_start, period_end):
    days = (period_end - period_start).days + 1
    return sum(1 for offset in range(days) if (period_start + timedelta(days=offset)).weekday() != 6)

def _auto_sync_month_salary(staff, month, year):
    # Skip owners
    if staff.role == 'owner':
        return None

    # Fetch existing
    sal = MonthlySalary.objects.filter(staff=staff, month=month, year=year).first()
    if sal and sal.status == 'finalized':
        return sal

    period_start, period_end = _salary_period(staff, month, year)

    # Calculate actual present days from the staff member's configured salary cycle.
    att = Attendance.objects.filter(staff=staff, date__range=(period_start, period_end))
    present_count = att.filter(attendance_type='present').count()
    paid_leave_count = att.filter(attendance_type__in=['holiday', 'leave']).count()
    half_count = att.filter(attendance_type='half_day').count()
    
    # Calculate present count as Decimal properly
    present_days = Decimal(str(present_count)) + Decimal(str(paid_leave_count)) + (Decimal('0.5') * Decimal(str(half_count)))
    total_hours = att.aggregate(s=Sum('total_hours'))['s'] or Decimal('0')

    working_days = _working_days_in_period(period_start, period_end)

    # base and calc
    base = staff.base_salary or Decimal('0')
    if working_days > 0:
        per_day = base / Decimal(str(working_days))
        calculated = per_day * present_days
    else:
        calculated = Decimal('0')

    # Salary is fully independent of expense claims.
    total_expenses = Decimal('0')

    # Final logic
    deductions = sal.deductions if sal else Decimal('0')
    net = calculated - deductions

    if sal:
        sal.base_salary = base
        sal.period_start = period_start
        sal.period_end = period_end
        sal.working_days = working_days
        sal.present_days = present_days
        sal.total_hours = total_hours
        sal.calculated_salary = calculated
        sal.total_expenses = total_expenses
        sal.deductions = deductions
        sal.net_salary = net
        sal.save()
        return sal
    else:
        return MonthlySalary.objects.create(
            staff=staff, month=month, year=year,
            period_start=period_start, period_end=period_end,
            working_days=working_days, present_days=present_days,
            total_hours=total_hours, base_salary=base, calculated_salary=calculated,
            total_expenses=total_expenses, deductions=deductions, net_salary=net,
            status='draft'
        )

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def salary_list(request):
    """GET /salary/ - list salaries. Supports ?staff_id=&month=&year= filters."""
    user = request.user
    qs = MonthlySalary.objects.select_related('staff')

    if user.role != 'owner':
        qs = qs.filter(staff=user)

    staff_id = request.query_params.get('staff_id')
    if staff_id:
        qs = qs.filter(staff_id=staff_id)
    month_param = request.query_params.get('month')
    if month_param:
        qs = qs.filter(month=int(month_param))
    year_param = request.query_params.get('year')
    if year_param:
        qs = qs.filter(year=int(year_param))

    # Auto-calculate and sync non-finalized records for all matching active staff
    # If the user queries a specific month and year
    if month_param and year_param:
        m, y = int(month_param), int(year_param)
        staff_qs = User.objects.filter(is_active=True).exclude(role='owner')
        
        if user.role != 'owner':
            staff_qs = staff_qs.filter(id=user.id)
        if staff_id:
            staff_qs = staff_qs.filter(id=staff_id)
            
        for stf in staff_qs:
            _auto_sync_month_salary(stf, m, y)

    return Response(MonthlySalarySerializer(qs, many=True).data)


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def salary_finalize(request, pk):
    """POST /salary/{id}/finalize/ - mark salary as finalized."""
    if request.user.role != 'owner':
        return Response({'detail': 'Only owners.'}, status=status.HTTP_403_FORBIDDEN)
    salary = get_object_or_404(MonthlySalary, pk=pk)
    salary.status = 'finalized'
    salary.save()
    return Response(MonthlySalarySerializer(salary).data)


# ─── STAFF PROFILE (owner manages staff data) ────────────────────────────────

@api_view(['PATCH'])
@permission_classes([permissions.IsAuthenticated])
def owner_update_staff(request, staff_id):
    """Owner updates staff profile data (salary, date_of_joining, bank, etc.)."""
    if request.user.role != 'owner':
        return Response({'detail': 'Only owners.'}, status=status.HTTP_403_FORBIDDEN)
    staff = get_object_or_404(User, pk=staff_id)
    allowed_fields = ['first_name', 'last_name', 'phone', 'address',
                      'date_of_joining', 'bank_account', 'base_salary', 'salary_cycle_start_day',
                      'is_supervisor', 'supervisor',
                      'sup_can_view_salary', 'sup_can_view_bank_account',
                      'sup_can_view_attendance', 'sup_can_view_expenses',
                      'sup_can_edit_profile', 'sup_can_view_samples',
                      'sup_can_approve_samples',
                      'employee_id', 'designation', 'staff_type', 'shift',
                      'sample_request_day', 'is_expense_enabled', 'handover_sources']
    serializer = UserSerializer(staff, data={key: request.data[key] for key in allowed_fields if key in request.data},
                                partial=True, context={'request': request})
    serializer.is_valid(raise_exception=True)
    serializer.save()
    return Response(serializer.data)


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def pending_staff_list(request):
    """GET /pending-staff/ - List staff awaiting approval."""
    if request.user.role != 'owner':
        return Response({'detail': 'Only owners.'}, status=status.HTTP_403_FORBIDDEN)
    pending = User.objects.filter(is_approved=False, role='staff')
    return Response(UserSerializer(pending, many=True).data)


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def approve_staff(request, staff_id):
    """POST /approve-staff/{id}/ - Owner approves or rejects staff registration."""
    if request.user.role != 'owner':
        return Response({'detail': 'Only owners.'}, status=status.HTTP_403_FORBIDDEN)
    staff = get_object_or_404(User, pk=staff_id)
    action_val = request.data.get('action', 'approve')
    if action_val == 'approve':
        staff.is_approved = True
        staff.save()
        return Response({'detail': 'Staff approved.', 'user': UserSerializer(staff).data})
    elif action_val == 'reject':
        staff.delete()
        return Response({'detail': 'Staff registration rejected.'})
    return Response({'detail': 'Action must be approve or reject.'}, status=status.HTTP_400_BAD_REQUEST)


# ─── EXPENSE SUMMARY ─────────────────────────────────────────────────────────

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def expense_summary(request):
    """GET /expense-summary/ - summary cards data for expense list page."""
    qs, cat_id, err = _filter_expense_claims(
        request, ExpenseClaim.objects.all(), apply_status=False
    )
    if err is not None:
        return err

    if cat_id is not None:
        items_qs = ExpenseItem.objects.filter(claim__in=qs, category_id=cat_id)
        approved_total = items_qs.filter(claim__status='approved').aggregate(s=Sum('calculated_amount'))['s'] or Decimal('0')
        pending_total = items_qs.filter(claim__status='pending').aggregate(s=Sum('calculated_amount'))['s'] or Decimal('0')
        rejected_total = items_qs.filter(claim__status='rejected').aggregate(s=Sum('calculated_amount'))['s'] or Decimal('0')
    else:
        approved_total = qs.filter(status='approved').aggregate(s=Sum('total_amount'))['s'] or Decimal('0')
        pending_total = qs.filter(status='pending').aggregate(s=Sum('total_amount'))['s'] or Decimal('0')
        rejected_total = qs.filter(status='rejected').aggregate(s=Sum('total_amount'))['s'] or Decimal('0')
    rejected_count = qs.filter(status='rejected').count()
    total_claims = qs.count()
    total_amount = approved_total + pending_total + rejected_total

    return Response({
        'total': str(total_amount),
        'approved': str(approved_total),
        'pending': str(pending_total),
        'rejected': str(rejected_total),
        'rejected_count': rejected_count,
        'total_claims': total_claims,
    })


# ─── EXPENSE CLAIM CREATE WITH RECEIPT ────────────────────────────────────────

@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def expense_claim_create_multipart(request):
    """Staff creates an expense claim with items and receipt images via multipart."""
    date_val = request.data.get('date')
    remarks_val = request.data.get('remarks', '')
    items_count = int(request.data.get('items_count', 0))

    if not date_val or items_count == 0:
        return Response({'detail': 'Date and at least one item required.'}, status=status.HTTP_400_BAD_REQUEST)

    claim = ExpenseClaim.objects.create(
        staff=request.user,
        date=date_val,
        remarks=remarks_val,
    )

    total = Decimal('0')
    for i in range(items_count):
        cat_id = request.data.get(f'items[{i}][category_id]')
        qty = Decimal(str(request.data.get(f'items[{i}][quantity]', 1)))
        desc = request.data.get(f'items[{i}][description]', '')
        raw_amount = request.data.get(f'items[{i}][amount]', 0)
        receipt = request.FILES.get(f'items[{i}][receipt_image]')

        category = get_object_or_404(ExpenseCategory, pk=cat_id)

        if category.calculation_type == 'fixed':
            amount = category.rate
        elif category.calculation_type == 'per_km':
            amount = category.rate * qty
        elif category.calculation_type == 'per_visit':
            amount = category.rate * qty
        else:
            amount = Decimal(str(raw_amount))

        if category.max_amount > 0:
            amount = min(amount, category.max_amount)

        ExpenseItem.objects.create(
            claim=claim,
            category=category,
            description=desc,
            quantity=qty,
            calculated_amount=amount,
            receipt_image=receipt,
        )
        total += amount

    claim.total_amount = total
    claim.save()
    return Response(
        ExpenseClaimSerializer(
            ExpenseClaim.objects.prefetch_related('items__category').get(pk=claim.pk)
        ).data,
        status=status.HTTP_201_CREATED,
    )


# ─── STAFF VISIT REPORT ──────────────────────────────────────────────────────



@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def staff_visit_report(request, staff_id):
    """GET /staff/{staff_id}/visit-report/?date=&month=&year=&start_date=&end_date= - Staff visit report with doctor-wise visit counts."""
    if not _can_view_staff(request.user, staff_id):
        return Response({'detail': 'Permission denied.'}, status=status.HTTP_403_FORBIDDEN)

    staff = get_object_or_404(User, pk=staff_id)
    report_date = request.query_params.get('date')
    start_date = request.query_params.get('start_date')
    end_date = request.query_params.get('end_date')
    month = request.query_params.get('month')
    year = request.query_params.get('year')

    qs = DoctorVisit.objects.filter(participant_filter(staff.pk)).select_related('doctor', 'doctor__hospital', 'product_promoted', 'staff', 'abm_supervisor').prefetch_related('products_shown', 'sample_requests', 'sample_requests__product')
    import calendar
    if report_date:
        try:
            target_date = datetime.strptime(report_date, '%Y-%m-%d').date()
        except ValueError:
            return Response({'detail': 'Invalid date format.'}, status=status.HTTP_400_BAD_REQUEST)
        start_dt = timezone.make_aware(datetime.combine(target_date, datetime.min.time()))
        end_dt = timezone.make_aware(datetime.combine(target_date, datetime.max.time()))
        qs = qs.filter(visit_time__range=(start_dt, end_dt))
    elif start_date and end_date:
        try:
            sd = datetime.strptime(start_date, '%Y-%m-%d').date()
            ed = datetime.strptime(end_date, '%Y-%m-%d').date()
        except ValueError:
            return Response({'detail': 'Invalid date format.'}, status=status.HTTP_400_BAD_REQUEST)
        start_dt = timezone.make_aware(datetime.combine(sd, datetime.min.time()))
        end_dt = timezone.make_aware(datetime.combine(ed, datetime.max.time()))
        qs = qs.filter(visit_time__range=(start_dt, end_dt))
    else:
        if month or year:
            y = int(year) if year else timezone.localdate().year
            m = int(month) if month else timezone.localdate().month
            _, num_days = calendar.monthrange(y, m)
            sd = date(y, m, 1)
            ed = date(y, m, num_days)
            start_dt = timezone.make_aware(datetime.combine(sd, datetime.min.time()))
            end_dt = timezone.make_aware(datetime.combine(ed, datetime.max.time()))
            qs = qs.filter(visit_time__range=(start_dt, end_dt))

    # If date mode or date-range mode, return individual visit entries
    if report_date or (start_date and end_date):
        visits = qs.order_by('visit_time')
        visit_list = []
        for v in visits:
            products_shown_list = [{'id': p.id, 'name': p.name} for p in v.products_shown.all()]
            sample_reqs = v.sample_requests.all()
            sample_requests_list = [
                {
                    'id': sr.id,
                    'product_name': sr.product.name,
                    'quantity_requested': sr.quantity_requested,
                    'quantity_given': sr.quantity_given,
                    'status': sr.status,
                }
                for sr in sample_reqs
            ]
            visit_list.append({
                'id': v.id,
                'doctor_name': v.doctor.name,
                'hospital_name': v.doctor.hospital.name if v.doctor.hospital else '',
                'specialization': v.doctor.specialization or '',
                'product_promoted': v.product_promoted.name if v.product_promoted else None,
                'products_shown': products_shown_list,
                'visit_time': v.visit_time,
                'date': v.visit_time.strftime('%Y-%m-%d') if v.visit_time else None,
                'notes': v.notes,
                'latitude': str(v.latitude) if v.latitude else None,
                'longitude': str(v.longitude) if v.longitude else None,
                'activated_asked': v.activated_asked,
                'sample_asked': v.sample_asked,
                'sample_given': v.sample_given,
                'sample_count': len(sample_reqs),
                'sample_requests': sample_requests_list,
                'meeting_done_with': v.meeting_done_with or [],
                'staff': v.staff_id,
                'staff_name': v.staff.get_full_name(),
                'abm_supervisor': v.abm_supervisor_id,
                'abm_supervisor_name': v.abm_supervisor.get_full_name() if v.abm_supervisor else None,
            })
        return Response({
            'staff_id': staff.id,
            'staff_name': staff.get_full_name(),
            'date': report_date or f'{start_date} to {end_date}',
            'total_visits': len(visit_list),
            'unique_doctors': len(set(v['doctor_name'] for v in visit_list)),
            'unique_hospitals': len(set(v['hospital_name'] for v in visit_list)),
            'summary': {
                'total_visits': len(visit_list),
                'unique_doctors': len(set(v['doctor_name'] for v in visit_list)),
                'unique_hospitals': len(set(v['hospital_name'] for v in visit_list)),
            },
            'visits': visit_list,
        })

    doctor_visits = (
        qs.values('doctor__id', 'doctor__name', 'doctor__hospital__name', 'doctor__specialization')
        .annotate(
            visit_count=Count('id'),
            last_visit=Max('visit_time'),
        )
        .order_by('-visit_count')
    )

    total_visits = qs.count()
    unique_doctors = qs.values('doctor').distinct().count()
    unique_hospitals = qs.values('doctor__hospital').distinct().count()

    report = []
    for dv in doctor_visits:
        report.append({
            'doctor_id': dv['doctor__id'],
            'doctor_name': dv['doctor__name'],
            'hospital_name': dv['doctor__hospital__name'],
            'specialization': dv['doctor__specialization'] or '',
            'visit_count': dv['visit_count'],
            'last_visit': dv['last_visit'],
        })

    return Response({
        'staff_id': staff.id,
        'staff_name': staff.get_full_name(),
        'total_visits': total_visits,
        'unique_doctors': unique_doctors,
        'unique_hospitals': unique_hospitals,
        'summary': {
            'total_visits': total_visits,
            'unique_doctors': unique_doctors,
            'unique_hospitals': unique_hospitals,
        },
        'month': int(month) if month else None,
        'year': int(year) if year else None,
        'doctors': report,
    })


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
@throttle_classes([ExportRateThrottle])
def staff_visit_report_pdf(request, staff_id):
    """GET /staff/{staff_id}/visit-report/pdf/?month=&year= - PDF version of visit report."""
    if not _can_view_staff(request.user, staff_id):
        return Response({'detail': 'Permission denied.'}, status=status.HTTP_403_FORBIDDEN)

    from django.http import HttpResponse
    from reportlab.lib.pagesizes import A4
    from reportlab.lib import colors
    from reportlab.platypus import SimpleDocTemplate, Table, TableStyle, Paragraph, Spacer
    from reportlab.lib.styles import getSampleStyleSheet
    import io

    staff = get_object_or_404(User, pk=staff_id)
    month = request.query_params.get('month')
    year = request.query_params.get('year')

    qs = DoctorVisit.objects.filter(participant_filter(staff.pk)).select_related('doctor', 'doctor__hospital')
    if month:
        qs = qs.filter(visit_time__month=int(month))
    if year:
        qs = qs.filter(visit_time__year=int(year))

    doctor_visits = (
        qs.values('doctor__name', 'doctor__hospital__name', 'doctor__specialization')
        .annotate(visit_count=Count('id'), last_visit=Max('visit_time'))
        .order_by('-visit_count')
    )

    buffer = io.BytesIO()
    doc = SimpleDocTemplate(buffer, pagesize=A4)
    styles = getSampleStyleSheet()
    elements = []

    period = ''
    if month and year:
        period = f" - {calendar.month_name[int(month)]} {year}"
    elif year:
        period = f" - {year}"

    elements.append(Paragraph("<b>Staff Visit Report</b>", styles['Title']))
    elements.append(Paragraph(f"<b>{escape(staff.get_full_name())}</b>{escape(period)}", styles['Heading2']))
    elements.append(Paragraph(f"Total Visits: {qs.count()} | Unique Doctors: {qs.values('doctor').distinct().count()}", styles['Normal']))
    elements.append(Spacer(1, 20))

    if doctor_visits:
        table_data = [['Doctor', 'Hospital', 'Specialization', 'Visits', 'Last Visit']]
        for dv in doctor_visits:
            last_dt = dv['last_visit'].strftime('%d %b %Y') if dv['last_visit'] else '—'
            table_data.append([
                f"Dr. {dv['doctor__name']}",
                dv['doctor__hospital__name'] or '',
                dv['doctor__specialization'] or '',
                str(dv['visit_count']),
                last_dt,
            ])

        t = Table(table_data, colWidths=[120, 120, 90, 50, 90])
        t.setStyle(TableStyle([
            ('BACKGROUND', (0, 0), (-1, 0), colors.HexColor('#2563EB')),
            ('TEXTCOLOR', (0, 0), (-1, 0), colors.white),
            ('ALIGN', (3, 0), (3, -1), 'CENTER'),
            ('FONTNAME', (0, 0), (-1, 0), 'Helvetica-Bold'),
            ('FONTSIZE', (0, 0), (-1, -1), 8),
            ('BOTTOMPADDING', (0, 0), (-1, 0), 8),
            ('TOPPADDING', (0, 0), (-1, -1), 6),
            ('GRID', (0, 0), (-1, -1), 0.5, colors.HexColor('#D1D5DB')),
            ('ROWBACKGROUNDS', (0, 1), (-1, -1), [colors.white, colors.HexColor('#F9FAFB')]),
        ]))
        elements.append(t)
    else:
        elements.append(Paragraph("No visits found for this period.", styles['Normal']))

    doc.build(elements)
    buffer.seek(0)

    response = HttpResponse(buffer, content_type='application/pdf')
    safe_name = "".join(
        ch if (ch.isalnum() or ch in ('_', '-')) else '_'
        for ch in (staff.get_full_name() or staff.username).replace(' ', '_')
    ) or f'staff_{staff.pk}'
    response['Content-Disposition'] = f'attachment; filename="visit_report_{safe_name}_{month or "all"}_{year or "all"}.pdf"'
    return response



# ─── STAFF DOCTORS LIST (for supervisor) ─────────────────────────────────────

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def staff_doctors_list(request, staff_id):
    """GET /staff/{staff_id}/doctors/ - supervisors/owner see doctors created by a staff (including active handovers)."""
    if not _can_view_staff(request.user, staff_id):
        return Response({'detail': 'Permission denied.'}, status=status.HTTP_403_FORBIDDEN)
    target_user = User.objects.filter(pk=staff_id).first()
    sources = list(handed_over_staff_ids(target_user)) if target_user else []
    scope = Q(created_by_id=staff_id) | Q(created_by_id__in=sources)
    if target_user and target_user.is_supervisor:
        scope |= participant_doctor_filter(target_user.pk)
    doctors = doctor_recency(with_doctor_status(Doctor.objects.filter(scope).select_related('hospital', 'created_by'), staff_id), target_user)
    search = request.query_params.get('search')
    if search:
        doctors = doctors.filter(
            Q(name__icontains=search) |
            Q(specialization__icontains=search) |
            Q(hospital__name__icontains=search)
        )
    data = DoctorListSerializer(doctors, many=True, context={'request': request}).data
    return Response(data)


# ─── TIMELINE DATE RANGE ─────────────────────────────────────────────────────

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def timeline_dates_list(request, staff_id):
    """GET /staff/{staff_id}/timeline-dates/ - list all dates with punch sessions."""
    if not _can_view_staff(request.user, staff_id):
        return Response({'detail': 'Permission denied.'}, status=status.HTTP_403_FORBIDDEN)
    sessions = PunchSession.objects.filter(staff_id=staff_id).order_by('-date').values_list('date', flat=True)
    return Response({'dates': [d.isoformat() for d in sessions]})


# ─── SCHEDULED VISITS ────────────────────────────────────────────────────────

class ScheduledVisitViewSet(viewsets.ModelViewSet):
    serializer_class = ScheduledVisitSerializer
    permission_classes = [permissions.IsAuthenticated]

    def get_queryset(self):
        user = self.request.user
        qs = ScheduledVisit.objects.select_related('doctor', 'doctor__hospital', 'staff')
        if user.role == 'owner':
            staff_id = self.request.query_params.get('staff_id')
            if staff_id:
                qs = qs.filter(staff_id=staff_id)
        elif user.is_supervisor:
            sub_ids = list(user.subordinates.values_list('id', flat=True)) + [user.id]
            staff_id = self.request.query_params.get('staff_id')
            if staff_id:
                try:
                    if int(staff_id) in sub_ids:
                        qs = qs.filter(staff_id=staff_id)
                    else:
                        qs = qs.none()
                except ValueError:
                    qs = qs.none()
            else:
                qs = qs.filter(staff_id__in=sub_ids)
        else:
            qs = qs.filter(staff=user)
            staff_id = self.request.query_params.get('staff_id')
            if staff_id:
                qs = qs.filter(staff_id=staff_id)
        date_param = self.request.query_params.get('date')
        if date_param:
            qs = qs.filter(scheduled_date=date_param)
        return qs

    def perform_create(self, serializer):
        user = self.request.user
        # Owner/supervisor can assign a schedule to visible staff members;
        # regular staff always schedule for themselves.
        target = serializer.validated_data.get('staff')
        if target is not None and (user.role == 'owner' or user.is_supervisor):
            if user.role != 'owner' and target.pk not in visible_staff_ids(user):
                raise PermissionDenied('You can only schedule visits for yourself or your subordinates.')
            serializer.save()
        else:
            serializer.save(staff=user)


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def scheduled_visits_today(request):
    """GET /scheduled-visits/today/ - get scheduled visits for today.
    Owner: all staff. Supervisor: subordinates + self. Staff: own only."""
    today = timezone.localdate()
    base_qs = ScheduledVisit.objects.select_related('doctor', 'doctor__hospital', 'staff')
    user = request.user
    if user.role == 'owner':
        visits = base_qs.filter(scheduled_date=today, is_completed=False)
    elif user.is_supervisor:
        sub_ids = list(user.subordinates.values_list('id', flat=True)) + [user.id]
        visits = base_qs.filter(staff_id__in=sub_ids, scheduled_date=today, is_completed=False)
    else:
        visits = base_qs.filter(
            staff=user,
            scheduled_date=today, is_completed=False
        )
    data = ScheduledVisitSerializer(visits, many=True).data
    return Response(data)


# ─── SAMPLE REQUESTS ───────────────────────────────────────────────────────────────

@api_view(['GET', 'POST'])
@permission_classes([permissions.IsAuthenticated])
def sample_request_list_create(request):
    """
    GET  /sample-requests/  — list sample requests.
        Staff: sees only their own.
        Owner/supervisor: sees all (filterable by staff_id, status, product_id).
    POST /sample-requests/  — staff submits a new sample request for a doctor visit.
    """
    if request.method == 'GET':
        qs = SampleRequest.objects.select_related(
            'staff', 'doctor', 'doctor__hospital', 'product', 'visit', 'approved_by'
        )
        user = request.user
        if user.role != 'owner':
            if user.is_supervisor:
                team_ids = list(user.subordinates.values_list('id', flat=True)) + [user.id]
                qs = qs.filter(staff_id__in=team_ids)
            else:
                qs = qs.filter(staff=user)
        staff_id = request.query_params.get('staff_id')
        if staff_id:
            qs = qs.filter(staff_id=staff_id)

        status_filter = request.query_params.get('status')
        if status_filter:
            qs = qs.filter(status=status_filter)

        product_id = request.query_params.get('product_id')
        if product_id:
            qs = qs.filter(product_id=product_id)

        doctor_id = request.query_params.get('doctor_id')
        if doctor_id:
            qs = qs.filter(doctor_id=doctor_id)

        request_type_filter = request.query_params.get('request_type')
        if request_type_filter:
            qs = qs.filter(request_type=request_type_filter)
        
        start_date = request.query_params.get('start_date')
        if start_date:
            try:
                qs = qs.filter(created_at__date__gte=datetime.strptime(start_date, '%Y-%m-%d').date())
            except ValueError:
                pass
        end_date = request.query_params.get('end_date')
        if end_date:
            try:
                qs = qs.filter(created_at__date__lte=datetime.strptime(end_date, '%Y-%m-%d').date())
            except ValueError:
                pass
        qs = qs.order_by('-created_at')
        serializer = SampleRequestSerializer(qs, many=True, context={'request': request})
        return Response(serializer.data)


    # POST — staff only
    serializer = SampleRequestCreateSerializer(data=request.data, context={'request': request})
    if serializer.is_valid():
        sample_req = serializer.save()

        # Check if staff has supervisor and supervisor approval is enabled
        sup = request.user.supervisor
        if sample_req.request_type == 'owner_request' and sup and sup.sup_can_approve_samples:
            sample_req.status = 'pending_supervisor'
            sample_req.save(update_fields=['status'])

            # Send notification to supervisor
            ProductNotification.objects.create(
                product_name=sample_req.product.name,
                product=sample_req.product,
                recipient=sup,
                notification_type='sample_request_submitted',
                message=f"📦 New Sample Request from {request.user.get_full_name()}: {sample_req.product.name} (Qty: {sample_req.quantity_requested})",
            )
        elif sample_req.request_type == 'owner_request':
            from .weekly_samples import notify_reviewers
            notify_reviewers(sample_req)
        return Response(
            SampleRequestSerializer(sample_req, context={'request': request}).data,
            status=status.HTTP_201_CREATED,
        )
    return Response(serializer.errors, status=status.HTTP_400_BAD_REQUEST)


@api_view(['GET', 'PATCH'])
@permission_classes([permissions.IsAuthenticated])
def sample_request_detail(request, pk):
    """
    GET   /sample-requests/<pk>/  — retrieve a single sample request.
    PATCH /sample-requests/<pk>/action/  (handled by separate view below)
    """
    sample_req = get_object_or_404(SampleRequest, pk=pk)
    user = request.user
    if user.role != 'owner' and sample_req.staff_id not in visible_staff_ids(user):
        return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)

    serializer = SampleRequestSerializer(sample_req, context={'request': request})
    return Response(serializer.data)


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
@transaction.atomic
def sample_request_action(request, pk):
    """
    POST /sample-requests/<pk>/action/
    Owner/supervisor: supervisor_approve | approve | reject | fulfill
      { "action": "supervisor_approve" | "approve" | "reject" | "fulfill", "quantity_given": <int>, "owner_remarks": "..." }
    """
    sample_req = get_object_or_404(SampleRequest.objects.select_for_update(), pk=pk)
    user = request.user
    is_owner = user.role == 'owner'
    is_sup = user.is_supervisor and user.subordinates.filter(pk=sample_req.staff_id).exists()
    is_owner_or_sup = is_owner or is_sup
    is_own_request = user == sample_req.staff

    # Staff can only fulfill/reject their own requests
    if not is_owner_or_sup and not is_own_request:
        return Response({'detail': 'Permission denied.'}, status=status.HTTP_403_FORBIDDEN)

    serializer = SampleRequestActionSerializer(data=request.data)
    if not serializer.is_valid():
        return Response(serializer.errors, status=status.HTTP_400_BAD_REQUEST)

    action_val = serializer.validated_data['action']
    quantity_given = serializer.validated_data.get('quantity_given', 0)
    owner_remarks = serializer.validated_data.get('owner_remarks', '')

    # Supervisor Stage 1 Approval
    if sample_req.request_type == 'owner_request':
        if sample_req.status not in ('pending', 'pending_supervisor', 'supervisor_approved'):
            return Response({'detail': 'This request has already been processed.'}, status=409)
        if action_val == 'supervisor_approve' and sample_req.status != 'pending_supervisor':
            return Response({'detail': 'This request is not awaiting supervisor approval.'}, status=409)
        if action_val == 'supervisor_approve' and is_sup and not user.sup_can_approve_samples:
            return Response({'detail': 'Sample approval is disabled for this supervisor.'}, status=403)

    if action_val == 'supervisor_approve':
        if not is_sup and not is_owner:
            return Response({'detail': 'Only supervisor or owner can give stage 1 approval.'}, status=status.HTTP_403_FORBIDDEN)
        sample_req.status = 'supervisor_approved'
        sample_req.supervisor_approved_by = user
        sample_req.supervisor_remarks = owner_remarks
        sample_req.supervisor_approved_at = timezone.now()
        if quantity_given > 0:
            sample_req.quantity_requested = quantity_given
        sample_req.save()
        from .weekly_samples import notify_reviewers
        notify_reviewers(sample_req)
        return Response(SampleRequestSerializer(sample_req, context={'request': request}).data)

    # Staff/supervisors cannot perform final owner approval
    if action_val == 'approve' and not is_owner:
        return Response({'detail': 'Only owner can grant final approval.'}, status=status.HTTP_403_FORBIDDEN)
    if is_own_request and not is_owner_or_sup and action_val == 'approve':
        return Response({'detail': 'Staff cannot approve their own requests.'}, status=status.HTTP_403_FORBIDDEN)

    # Validate action matches request_type to prevent inventory corruption
    if action_val == 'approve' and sample_req.request_type == 'doctor_asked':
        return Response(
            {'detail': 'Cannot approve a doctor_asked request directly. Use fulfill instead.'},
            status=status.HTTP_400_BAD_REQUEST,
        )
    if action_val == 'fulfill' and sample_req.request_type == 'owner_request':
        return Response(
            {'detail': 'Cannot fulfill an owner_request. Use approve instead.'},
            status=status.HTTP_400_BAD_REQUEST,
        )

    status_map = {'approve': 'approved', 'reject': 'rejected', 'fulfill': 'fulfilled'}
    if action_val not in status_map:
        return Response({'detail': f'Invalid action: {action_val}'}, status=status.HTTP_400_BAD_REQUEST)

    previous_status = sample_req.status
    sample_req.status = status_map[action_val]
    if action_val == 'reject':
        if previous_status == 'pending_supervisor' and is_sup:
            sample_req.supervisor_approved_by = user
            sample_req.supervisor_remarks = owner_remarks
            sample_req.supervisor_approved_at = timezone.now()
        else:
            sample_req.owner_remarks = owner_remarks
            sample_req.approved_by = user
    else:
        sample_req.owner_remarks = owner_remarks
        sample_req.approved_by = user

    if action_val == 'approve':
        qty = quantity_given or sample_req.quantity_requested
        sample_req.quantity_given = qty
        # Auto-add to staff inventory when owner approves an owner_request
        if sample_req.request_type == 'owner_request':
            inv, _ = StaffSampleInventory.objects.get_or_create(
                staff=sample_req.staff, product=sample_req.product,
                defaults={'quantity': 0, 'total_given': 0},
            )
            from django.db.models import F
            StaffSampleInventory.objects.filter(pk=inv.pk).update(
                quantity=F('quantity') + qty, updated_at=timezone.now())

    if action_val == 'fulfill':
        qty = quantity_given or sample_req.quantity_requested
        sample_req.quantity_given = qty
        # Deduct from staff sample inventory
        inv, _ = StaffSampleInventory.objects.get_or_create(
            staff=sample_req.staff, product=sample_req.product,
            defaults={'quantity': 0, 'total_given': 0},
        )
        if inv.quantity < qty:
            return Response(
                {'detail': f'Insufficient stock. Staff has {inv.quantity} but tried to give {qty}.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        inv.quantity -= qty
        inv.total_given += qty
        inv.save()
        # If doctor_asked, create a SampleGivenItem record
        if sample_req.request_type == 'doctor_asked':
            SampleGivenItem.objects.create(
                visit=sample_req.visit,
                doctor=sample_req.doctor,
                staff=sample_req.staff,
                product=sample_req.product,
                quantity=qty,
            )
    sample_req.save()

    return Response(SampleRequestSerializer(sample_req, context={'request': request}).data)


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def sample_request_summary(request):
    """
    GET /sample-requests/summary/
    Aggregated sample requests: owners see all, supervisors their team, staff their own.
    Shows per-product totals and, for each product, a doctor-level breakdown
    with the promoted product name and quantity given.

    Optional filters: status, staff_id, product_id
    """
    qs = SampleRequest.objects.select_related(
        'staff', 'doctor', 'doctor__hospital', 'product', 'visit'
    ).filter(request_type='doctor_asked', doctor__isnull=False)

    user = request.user
    if user.role != 'owner':
        if user.is_supervisor:
            staff_ids = list(user.subordinates.values_list('id', flat=True)) + [user.id]
            qs = qs.filter(staff_id__in=staff_ids)
        else:
            qs = qs.filter(staff=user)

    status_filter = request.query_params.get('status')
    if status_filter:
        qs = qs.filter(status=status_filter)

    staff_id = request.query_params.get('staff_id')
    if staff_id:
        qs = qs.filter(staff_id=staff_id)

    product_id = request.query_params.get('product_id')
    if product_id:
        qs = qs.filter(product_id=product_id)

    # Group by product
    product_map = {}
    for sr in qs:
        pid = sr.product_id
        if pid not in product_map:
            product_map[pid] = {
                'product_id': pid,
                'product_name': sr.product.name,
                'total_requested': 0,
                'total_given': 0,
                'pending_count': 0,
                'doctor_breakdown': {},
            }
        entry = product_map[pid]
        entry['total_requested'] += sr.quantity_requested
        entry['total_given'] += sr.quantity_given
        if sr.status == 'pending':
            entry['pending_count'] += 1

        # A shared doctor is not shared ownership of sample requests.
        doctor_staff = (sr.doctor_id, sr.staff_id)
        if doctor_staff not in entry['doctor_breakdown']:
            entry['doctor_breakdown'][doctor_staff] = {
                'doctor_id': sr.doctor_id,
                'staff_id': sr.staff_id,
                'doctor_name': sr.doctor.name if sr.doctor else '',
                'hospital_name': sr.doctor.hospital.name if sr.doctor and sr.doctor.hospital else '',
                'promoted_product': sr.product.name if sr.product else '',
                'quantity_requested': 0,
                'quantity_given': 0,
                'visit_ids': [],
                'staff_names': set(),
            }
        doc_entry = entry['doctor_breakdown'][doctor_staff]
        doc_entry['quantity_requested'] += sr.quantity_requested
        doc_entry['quantity_given'] += sr.quantity_given
        doc_entry['visit_ids'].append(sr.visit_id)
        doc_entry['staff_names'].add(sr.staff.get_full_name() or sr.staff.username)

    # Flatten for response
    result = []
    for entry in product_map.values():
        doctor_list = []
        for doc in entry['doctor_breakdown'].values():
            doc['staff_names'] = list(doc['staff_names'])
            doctor_list.append(doc)
        result.append({
            'product_id': entry['product_id'],
            'product_name': entry['product_name'],
            'total_requested': entry['total_requested'],
            'total_given': entry['total_given'],
            'pending_count': entry['pending_count'],
            'doctor_breakdown': doctor_list,
        })

    return Response(result)



@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def sample_request_weekly_draft(request):
    """
    GET /sample-requests/weekly-draft/
    Staff view: aggregates pending doctor_asked samples for the staff member to review
    before submitting a consolidated batch request to the owner.
    """
    user = request.user
    from .weekly_samples import period_start, weekly_draft_items
    result = weekly_draft_items(user)
    start = period_start(user)
    submitted = bool(user.last_sample_request_date and user.last_sample_request_date >= start and SampleRequest.objects.filter(staff=user, request_type='owner_request', created_at__date__gte=start).exists())
    return Response({
        'submitted_this_period': submitted,
        'period_start': start,
        'sample_request_day': getattr(user, 'sample_request_day', 'Monday'),
        'last_sample_request_date': user.last_sample_request_date if submitted else None,
        'items': result,
    })


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def sample_request_batch_owner_request(request):
    """
    POST /sample-requests/batch-owner-request/
    Staff submits their confirmed weekly sample requisitions as 'owner_request'.
    """
    from django.db import transaction
    from django.utils import timezone
    from rest_framework import serializers as drf_serializers
    from .weekly_samples import period_start, notify_reviewers

    class BatchItem(drf_serializers.Serializer):
        product_id = drf_serializers.PrimaryKeyRelatedField(queryset=Product.objects.all())
        quantity_requested = drf_serializers.IntegerField(min_value=1, max_value=2147483647)
        notes = drf_serializers.CharField(required=False, allow_blank=True, default='Weekly requisition submitted by staff.')

    items = request.data.get('items', [])
    if not isinstance(items, list) or not items:
        return Response({'detail': 'Add at least one product before submitting.'}, status=400)
    serializer = BatchItem(data=items, many=True)
    serializer.is_valid(raise_exception=True)
    validated = serializer.validated_data
    ids = [item['product_id'].pk for item in validated]
    if len(ids) != len(set(ids)):
        return Response({'detail': 'Include each product only once.'}, status=400)
    with transaction.atomic():
        user = User.objects.select_for_update().get(pk=request.user.pk)
        start = period_start(user)
        if user.last_sample_request_date and user.last_sample_request_date >= start:
            # Old versions could stamp a date without creating a request.
            if SampleRequest.objects.filter(staff=user, request_type='owner_request', created_at__date__gte=start).exists():
                return Response({'detail': 'Your weekly request has already been submitted.'}, status=409)
        supervisor = user.supervisor
        supervisor = supervisor if (supervisor and supervisor.is_active and
                                    supervisor.is_supervisor and supervisor.sup_can_approve_samples) else None
        created_ids = []
        for item in validated:
            sr = SampleRequest.objects.create(
                staff=user, product=item['product_id'], quantity_requested=item['quantity_requested'],
                request_type='owner_request', status='pending_supervisor' if supervisor else 'pending',
                notes=item['notes'],
            )
            notify_reviewers(sr, supervisor)
            created_ids.append(sr.pk)
        user.last_sample_request_date = timezone.localdate()
        user.save(update_fields=['last_sample_request_date'])
    return Response({'detail': 'Weekly requisition submitted for review.', 'created_count': len(created_ids)}, status=201)


    
# ─── SAMPLE INVENTORY ──────────────────────────────────────────────────────────

@api_view(['GET', 'POST'])
@permission_classes([permissions.IsAuthenticated])
def sample_inventory_list(request):
    """
    GET  /sample-inventory/  — list sample inventory.
        Staff: sees own inventory.
        Owner/supervisor: sees all (filterable by staff_id).
    POST /sample-inventory/  — owner/supervisor assigns samples to a staff member.
        { "staff": <id>, "product": <id>, "quantity": <int> }
    """
    user = request.user

    if request.method == 'GET':
        qs = StaffSampleInventory.objects.select_related('staff', 'product')
        if user.role != 'owner':
            if user.is_supervisor:
                qs = qs.filter(staff_id__in=visible_staff_ids(user))
            else:
                qs = qs.filter(staff=user)
        if user.role == 'owner' or user.is_supervisor:
            staff_id = request.query_params.get('staff_id')
            if staff_id:
                qs = qs.filter(staff_id=staff_id)
        qs = qs.order_by('staff__first_name', 'product__name')        
        serializer = StaffSampleInventorySerializer(qs, many=True)
        return Response(serializer.data)

    # POST — owner/supervisor assigns stock
    if user.role != 'owner' and not user.is_supervisor:
        return Response({'detail': 'Only owner or supervisor can assign samples.'},
                        status=status.HTTP_403_FORBIDDEN)

    staff_id = request.data.get('staff')
    product_id = request.data.get('product')
    quantity = request.data.get('quantity', 0)

    if not staff_id or not product_id:
        return Response({'detail': 'staff and product are required.'}, status=status.HTTP_400_BAD_REQUEST)

    try:
        target_staff_id = int(staff_id)
    except (ValueError, TypeError):
        return Response({'detail': 'Invalid staff id.'}, status=status.HTTP_400_BAD_REQUEST)

    if user.role != 'owner' and target_staff_id not in visible_staff_ids(user):
        return Response({'detail': 'You can only manage stock for your team.'}, status=status.HTTP_403_FORBIDDEN)

    try:
        quantity = int(quantity)
        if quantity < 0:
            raise ValueError
    except (ValueError, TypeError):
        return Response({'detail': 'quantity must be a non-negative integer.'}, status=status.HTTP_400_BAD_REQUEST)

    inv, _ = StaffSampleInventory.objects.get_or_create(
        staff_id=staff_id, product_id=product_id,
        defaults={'quantity': 0, 'total_given': 0},
    )
    inv.quantity += quantity
    inv.save()
    serializer = StaffSampleInventorySerializer(inv)
    return Response(serializer.data, status=status.HTTP_200_OK)

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def all_given_logs(request):
    """
    GET /sample-inventory/all-given-logs/
    Returns all SampleGivenItem records for the user.
    """
    user = request.user
    qs = SampleGivenItem.objects.select_related('doctor', 'visit', 'visit__doctor', 'product', 'staff').all()
    if not user.is_owner:
        qs = qs.filter(staff_id__in=visible_staff_ids(user))
    staff_id = request.query_params.get('staff_id')
    if staff_id:
        qs = qs.filter(staff_id=staff_id)

    doctor_id = request.query_params.get('doctor_id')
    if doctor_id:
        from django.db.models import Q
        qs = qs.filter(Q(doctor_id=doctor_id) | Q(visit__doctor_id=doctor_id))

    serializer = SampleGivenItemSerializer(qs.order_by('-created_at'), many=True, context={'request': request})
    return Response(serializer.data)
    
@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def inventory_product_given_log(request, product_id):
    """
    GET /sample-inventory/product-given-log/<product_id>/
    Staff: returns all SampleGivenItem records for their own inventory for the given product.
    Owner/supervisor: optionally filtered by staff_id, returns given log for that product.
    """
    user = request.user
    qs = SampleGivenItem.objects.select_related('doctor', 'visit', 'visit__doctor', 'product', 'staff').filter(
        product_id=product_id
    )
    if not user.is_owner:
        qs = qs.filter(staff_id__in=visible_staff_ids(user))
    staff_id = request.query_params.get('staff_id')
    if staff_id:
        qs = qs.filter(staff_id=staff_id)

    serializer = SampleGivenItemSerializer(qs.order_by('-created_at'), many=True, context={'request': request})
    return Response(serializer.data)


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def sample_inventory_summary(request):
    """
    GET /sample-inventory/summary/
    Owner/supervisor: per-staff breakdown of sample inventory with remaining and given counts.
    """
    user = request.user
    if user.role != 'owner' and not user.is_supervisor:
        return Response({'detail': 'Only owner or supervisor.'}, status=status.HTTP_403_FORBIDDEN)

    qs = StaffSampleInventory.objects.select_related('staff', 'product').all()

    if user.role != 'owner' and user.is_supervisor:
        team_ids = list(user.subordinates.values_list('id', flat=True)) + [user.id]
        qs = qs.filter(staff_id__in=team_ids)

    staff_id = request.query_params.get('staff_id')
    if staff_id:
        qs = qs.filter(staff_id=staff_id)

    # Group by staff
    staff_map = {}
    for inv in qs:
        sid = inv.staff_id
        if sid not in staff_map:
            staff_map[sid] = {
                'staff_id': sid,
                'staff_name': inv.staff.get_full_name(),
                'products': [],
                'total_remaining': 0,
                'total_given': 0,
            }
        staff_map[sid]['products'].append({
            'product_id': inv.product_id,
            'product_name': inv.product.name,
            'quantity': inv.quantity,
            'total_given': inv.total_given,
        })
        staff_map[sid]['total_remaining'] += inv.quantity
        staff_map[sid]['total_given'] += inv.total_given

    return Response(list(staff_map.values()))


# ─── LEAVE APPLICATION ───────────────────────────────────────────────────────

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def leave_application_list(request):
    """GET /leave-applications/ — list leave applications.
    Staff sees own applications; supervisors also see their direct subordinates.
    Owners see all applications. staff_id narrows the authorized results.
    Optional query params: status (pending|approved|rejected), staff_id
    """
    user = request.user
    qs = LeaveApplication.objects.select_related('staff', 'approved_by').all()
    if user.role != 'owner':
        qs = qs.filter(Q(staff=user) | Q(staff__supervisor=user)) if user.is_supervisor else qs.filter(staff=user)
    staff_id = request.query_params.get('staff_id')
    if staff_id:
        try:
            qs = qs.filter(staff_id=int(staff_id))
        except (TypeError, ValueError):
            return Response({'detail': 'Invalid staff_id.'}, status=400)

    status_filter = request.query_params.get('status')
    if status_filter:
        qs = qs.filter(status=status_filter)

    return Response(LeaveApplicationSerializer(qs, many=True).data)


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def leave_application_create(request):
    """POST /leave-applications/create/ — staff submits a leave application.
    Body: { leave_date: 'YYYY-MM-DD', reason: '...' }
    """
    serializer = LeaveApplicationSerializer(data=request.data)
    if not serializer.is_valid():
        return Response(serializer.errors, status=status.HTTP_400_BAD_REQUEST)
    with transaction.atomic():
        User.objects.select_for_update().get(pk=request.user.pk)
        if LeaveApplication.objects.filter(staff=request.user,
                leave_date=serializer.validated_data['leave_date'],
                status__in=['pending', 'approved']).exists():
            return Response({'detail': 'A pending or approved leave already exists for this date.'}, status=409)
        serializer.save(staff=request.user)
    return Response(serializer.data, status=status.HTTP_201_CREATED)


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
@transaction.atomic
def leave_application_action(request, pk):
    """POST /leave-applications/{id}/action/ — owner/supervisor approves or rejects.
    Body: { action: 'approved'|'rejected', remarks: '' }
    """
    if request.user.role != 'owner' and not request.user.is_supervisor:
        return Response({'detail': 'Only owner or supervisor can approve/reject.'}, status=status.HTTP_403_FORBIDDEN)

    leave = get_object_or_404(LeaveApplication.objects.select_for_update(), pk=pk)
    if request.user.pk == leave.staff_id:
        return Response({'detail': 'You cannot review your own leave.'}, status=403)
    if request.user.role != 'owner' and leave.staff.supervisor_id != request.user.pk:
        return Response({'detail': 'You can only review leave for your subordinates.'}, status=403)
    action_val = request.data.get('action')
    if action_val not in ('approved', 'rejected'):
        return Response({'detail': 'Action must be approved or rejected.'}, status=status.HTTP_400_BAD_REQUEST)

    if leave.status != 'pending':
        if leave.status == action_val:
            return Response(LeaveApplicationSerializer(leave).data)
        return Response({'detail': 'This request has already been decided.'}, status=409)
    remarks = request.data.get('remarks', '')
    if not isinstance(remarks, str):
        return Response({'detail': 'Remarks must be text.'}, status=400)
    if action_val == 'approved':
        existing = Attendance.objects.select_for_update().filter(staff=leave.staff, date=leave.leave_date).first()
        if existing and (existing.punch_session_id or existing.punch_in_time or
                         existing.punch_out_time or existing.total_hours or
                         existing.attendance_type in ('present', 'half_day')):
            return Response({'detail': 'Recorded work exists on this date. Resolve attendance before approving leave.'}, status=409)

    leave.status = action_val
    leave.approved_by = request.user
    leave.remarks = remarks.strip()
    leave.save()

    # If approved, also mark attendance as leave for that date
    if action_val == 'approved':
        att, _ = Attendance.objects.get_or_create(
            staff=leave.staff,
            date=leave.leave_date,
            defaults={
                'attendance_type': 'leave',
                'status': 'approved',
                'approved_by': request.user,
                'remarks': f'Leave approved: {leave.reason}',
            }
        )
        if _:
            pass  # freshly created
        else:
            att.attendance_type = 'leave'
            att.status = 'approved'
            att.approved_by = request.user
            att.remarks = f'Leave approved: {leave.reason}'
            att.save()

    return Response(LeaveApplicationSerializer(leave).data)


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
@throttle_classes([ExportRateThrottle])
def sample_report_pdf(request):
    """
    GET /sample-report/pdf/
    Generate a PDF report of sample inventory and usage.
    Filterable by staff_id.
    """
    from io import BytesIO
    from django.http import HttpResponse

    user = request.user
    inv_qs = StaffSampleInventory.objects.select_related('staff', 'product')
    sr_qs = SampleRequest.objects.select_related('staff', 'doctor', 'doctor__hospital', 'product').filter(
        request_type='doctor_asked', doctor__isnull=False
    )
    given_qs = SampleGivenItem.objects.select_related('staff', 'doctor', 'doctor__hospital', 'product')

    if user.role != 'owner':
        allowed_ids = visible_staff_ids(user) if user.is_supervisor else [user.id]
        inv_qs = inv_qs.filter(staff_id__in=allowed_ids)
        sr_qs = sr_qs.filter(staff_id__in=allowed_ids)
        given_qs = given_qs.filter(staff_id__in=allowed_ids)

    staff_filter = request.query_params.get('staff_id') if (user.role == 'owner' or user.is_supervisor) else user.id
    if staff_filter:
        inv_qs = inv_qs.filter(staff_id=staff_filter)
        sr_qs = sr_qs.filter(staff_id=staff_filter)
        given_qs = given_qs.filter(staff_id=staff_filter)

    try:
        from reportlab.lib.pagesizes import A4
        from reportlab.lib import colors
        from reportlab.platypus import SimpleDocTemplate, Table, TableStyle, Paragraph, Spacer
        from reportlab.lib.styles import getSampleStyleSheet
        from reportlab.lib.units import mm

        buffer = BytesIO()
        doc = SimpleDocTemplate(buffer, pagesize=A4, topMargin=20*mm, bottomMargin=20*mm)
        styles = getSampleStyleSheet()
        elements = []

        elements.append(Paragraph('Sample Report', styles['Title']))
        elements.append(Spacer(1, 10))

        # Inventory Table (Start-to-End Stock Audit)
        elements.append(Paragraph('Sample Stock Lifecycle (Approved vs Given vs Remaining)', styles['Heading2']))
        inv_data = [['Staff Member', 'Product', 'Total Approved', 'Total Given', 'Remaining']]
        for inv in inv_qs:
            total_approved = (inv.quantity or 0) + (inv.total_given or 0)
            inv_data.append([
                inv.staff.get_full_name(),
                inv.product.name,
                str(total_approved),
                str(inv.total_given),
                str(inv.quantity),
            ])
            

        if len(inv_data) > 1:
            t = Table(inv_data, colWidths=[110, 110, 75, 75, 70])
            t.setStyle(TableStyle([
                ('BACKGROUND', (0, 0), (-1, 0), colors.HexColor('#2563EB')),
                ('TEXTCOLOR', (0, 0), (-1, 0), colors.white),
                ('FONTNAME', (0, 0), (-1, 0), 'Helvetica-Bold'),
                ('FONTSIZE', (0, 0), (-1, -1), 9),
                ('GRID', (0, 0), (-1, -1), 0.5, colors.grey),
                ('ROWBACKGROUNDS', (0, 1), (-1, -1), [colors.white, colors.HexColor('#F3F4F6')]),
                ('ALIGN', (2, 0), (-1, -1), 'CENTER'),
            ]))
            elements.append(t)
        else:
            elements.append(Paragraph('No inventory data.', styles['Normal']))

        elements.append(Spacer(1, 20))

        # Sample Distribution Log Table
        elements.append(Paragraph('Sample Distribution Log (Itemized Given Samples)', styles['Heading2']))
        given_data = [['Date', 'Staff', 'Doctor', 'Hospital', 'Product', 'Given']]
        for g in given_qs.order_by('-created_at')[:100]:
            given_data.append([
                g.created_at.strftime('%Y-%m-%d') if g.created_at else '',
                g.staff.get_full_name() if g.staff else '',
                f'Dr. {g.doctor.name}' if g.doctor else '',
                g.doctor.hospital.name if g.doctor and g.doctor.hospital else '',
                g.product.name if g.product else '',
                str(g.quantity),
            ])

        if len(given_data) > 1:
            t3 = Table(given_data, colWidths=[60, 80, 90, 90, 80, 40])
            t3.setStyle(TableStyle([
                ('BACKGROUND', (0, 0), (-1, 0), colors.HexColor('#0891B2')),
                ('TEXTCOLOR', (0, 0), (-1, 0), colors.white),
                ('FONTNAME', (0, 0), (-1, 0), 'Helvetica-Bold'),
                ('FONTSIZE', (0, 0), (-1, -1), 8),
                ('GRID', (0, 0), (-1, -1), 0.5, colors.grey),
                ('ROWBACKGROUNDS', (0, 1), (-1, -1), [colors.white, colors.HexColor('#F3F4F6')]),
                ('ALIGN', (5, 0), (-1, -1), 'CENTER'),
            ]))
            elements.append(t3)
        else:
            elements.append(Paragraph('No given records found.', styles['Normal']))


        elements.append(Spacer(1, 20))

        # Sample Requests Table
        elements.append(Paragraph('Sample Requests', styles['Heading2']))
        sr_data = [['Date', 'Staff', 'Doctor', 'Product', 'Req.', 'Given', 'Status']]
        for sr in sr_qs.order_by('-created_at')[:100]:
            sr_data.append([
                sr.created_at.strftime('%Y-%m-%d') if sr.created_at else '',
                sr.staff.get_full_name(),
                f'Dr. {sr.doctor.name}',
                sr.product.name,
                str(sr.quantity_requested),
                str(sr.quantity_given),
                sr.status.capitalize(),
            ])

        if len(sr_data) > 1:
            t2 = Table(sr_data, colWidths=[60, 80, 80, 80, 45, 45, 50])
            t2.setStyle(TableStyle([
                ('BACKGROUND', (0, 0), (-1, 0), colors.HexColor('#059669')),
                ('TEXTCOLOR', (0, 0), (-1, 0), colors.white),
                ('FONTNAME', (0, 0), (-1, 0), 'Helvetica-Bold'),
                ('FONTSIZE', (0, 0), (-1, -1), 8),
                ('GRID', (0, 0), (-1, -1), 0.5, colors.grey),
                ('ROWBACKGROUNDS', (0, 1), (-1, -1), [colors.white, colors.HexColor('#F3F4F6')]),
                ('ALIGN', (4, 0), (-1, -1), 'CENTER'),
            ]))
            elements.append(t2)
        else:
            elements.append(Paragraph('No sample requests.', styles['Normal']))

        doc.build(elements)
        buffer.seek(0)
        response = HttpResponse(buffer.getvalue(), content_type='application/pdf')
        response['Content-Disposition'] = 'attachment; filename="sample_report.pdf"'
        return response

    except ImportError:
        # Fallback if reportlab not installed — return CSV
        import csv
        from django.http import HttpResponse as DjResponse
        response = DjResponse(content_type='text/csv')
        response['Content-Disposition'] = 'attachment; filename="sample_report.csv"'
        writer = csv.writer(response)
        writer.writerow(['Type', 'Date', 'Staff', 'Product', 'Doctor/Hospital', 'Total Approved', 'Total Given', 'Remaining', 'Status/Qty'])
        for inv in inv_qs:
            total_approved = (inv.quantity or 0) + (inv.total_given or 0)
            writer.writerow(['Inventory Audit', '', inv.staff.get_full_name(), inv.product.name, '', total_approved, inv.total_given, inv.quantity, 'Active'])
        for g_item in given_qs.order_by('-created_at')[:100]:
            hosp = g_item.doctor.hospital.name if g_item.doctor and g_item.doctor.hospital else ''
            doc_str = f'Dr. {g_item.doctor.name} ({hosp})' if g_item.doctor else ''
            writer.writerow(['Given Log', g_item.created_at.strftime('%Y-%m-%d') if g_item.created_at else '', g_item.staff.get_full_name() if g_item.staff else '', g_item.product.name if g_item.product else '', doc_str, '', '', g_item.quantity, 'Given'])
        for sr_item in sr_qs.order_by('-created_at')[:100]:
            writer.writerow(['Request', sr_item.created_at.strftime('%Y-%m-%d') if sr_item.created_at else '', sr_item.staff.get_full_name(), sr_item.product.name,
                             f'Dr. {sr_item.doctor.name}', '', '', sr_item.quantity_requested, sr_item.status])
        return response


# ─── DOCTOR VISITS REPORT PDF ────────────────────────────────────────────────

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
@throttle_classes([ExportRateThrottle])
def doctor_visits_report_pdf(request):
    """
    GET /reports/doctor-visits/pdf/
    Generates a PDF with doctor visit counts and last visit date.
    Query params:
        staff_id  — filter by staff (owner/supervisor only)
        start_date — YYYY-MM-DD
        end_date   — YYYY-MM-DD
    """
    from io import BytesIO
    from django.http import HttpResponse

    user = request.user
    if not (user.is_owner or user.is_supervisor):
        return Response({'detail': 'Permission denied.'}, status=403)

    start_date = request.query_params.get('start_date')
    end_date   = request.query_params.get('end_date')
    staff_id   = request.query_params.get('staff_id')

    qs = DoctorVisit.objects.all()
    if not user.is_owner:
        team_ids = visible_staff_ids(user)
        qs = qs.filter(Q(staff_id__in=team_ids) | Q(abm_supervisor=user))
    if staff_id:
        if not str(staff_id).isdigit():
            return Response({'detail': 'Invalid staff ID.'}, status=400)
        if not _can_view_staff(user, staff_id):
            return Response({'detail': 'Permission denied.'}, status=403)
        qs = qs.filter(participant_filter(staff_id))

    if start_date:
        try:
            sd = datetime.strptime(start_date, '%Y-%m-%d').date()
            sd_dt = timezone.make_aware(datetime.combine(sd, datetime.min.time()))
            qs = qs.filter(visit_time__gte=sd_dt)
        except (ValueError, TypeError):
            pass
    if end_date:
        try:
            ed = datetime.strptime(end_date, '%Y-%m-%d').date()
            ed_dt = timezone.make_aware(datetime.combine(ed, datetime.max.time()))
            qs = qs.filter(visit_time__lte=ed_dt)
        except (ValueError, TypeError):
            pass

    qs = qs.select_related('doctor', 'doctor__hospital', 'staff')

    # Aggregate: per doctor+staff
    rows = (
        qs.values(
            'doctor__name', 'doctor__hospital__name', 'doctor__specialization',
            'staff__first_name', 'staff__last_name',
        )
        .annotate(visit_count=Count('id'), last_visit=Max('visit_time'))
        .order_by('-visit_count')
    )

    try:
        from reportlab.lib.pagesizes import A4, landscape
        from reportlab.lib import colors
        from reportlab.platypus import SimpleDocTemplate, Table, TableStyle, Paragraph, Spacer
        from reportlab.lib.styles import getSampleStyleSheet
        from reportlab.lib.units import mm

        buffer = BytesIO()
        doc = SimpleDocTemplate(buffer, pagesize=landscape(A4),
                                topMargin=18*mm, bottomMargin=18*mm,
                                leftMargin=18*mm, rightMargin=18*mm)
        styles = getSampleStyleSheet()
        elements = []

        # ── Title block ─────────────────────────────────────────
        period_parts = []
        if start_date:
            period_parts.append(f"From {start_date}")
        if end_date:
            period_parts.append(f"To {end_date}")
        period_str = '  |  '.join(period_parts) if period_parts else 'All Time'

        staff_label = 'All Staff'
        if staff_id:
            try:
                s = User.objects.get(pk=int(staff_id))
                staff_label = s.get_full_name()
            except User.DoesNotExist:
                pass

        elements.append(Paragraph('Doctor Visit Report', styles['Title']))
        elements.append(Paragraph(
            f"Staff: <b>{escape(staff_label)}</b>  |  Period: <b>{escape(period_str)}</b>  |  "
            f"Total Visits: <b>{qs.count()}</b>  |  Unique Doctors: <b>{qs.values('doctor').distinct().count()}</b>",
            styles['Normal'],
        ))
        elements.append(Spacer(1, 12))

        # ── Table ────────────────────────────────────────────────
        header = ['#', 'Doctor', 'Hospital', 'Specialization', 'Staff', 'Visits', 'Last Visit']
        data = [header]
        for i, r in enumerate(rows, 1):
            last = r['last_visit'].strftime('%d %b %Y') if r['last_visit'] else '—'
            staff_name = f"{r['staff__first_name']} {r['staff__last_name']}".strip() or '—'
            data.append([
                str(i),
                f"Dr. {r['doctor__name']}",
                r['doctor__hospital__name'] or '—',
                r['doctor__specialization'] or '—',
                staff_name,
                str(r['visit_count']),
                last,
            ])

        if len(data) > 1:
            col_widths = [25, 130, 130, 100, 100, 45, 80]
            t = Table(data, colWidths=col_widths, repeatRows=1)
            t.setStyle(TableStyle([
                ('BACKGROUND',   (0, 0), (-1, 0), colors.HexColor('#2563EB')),
                ('TEXTCOLOR',    (0, 0), (-1, 0), colors.white),
                ('FONTNAME',     (0, 0), (-1, 0), 'Helvetica-Bold'),
                ('FONTSIZE',     (0, 0), (-1, -1), 8),
                ('ALIGN',        (0, 0), (0, -1), 'CENTER'),
                ('ALIGN',        (5, 0), (5, -1), 'CENTER'),
                ('ALIGN',        (6, 0), (6, -1), 'CENTER'),
                ('TOPPADDING',   (0, 0), (-1, -1), 5),
                ('BOTTOMPADDING',(0, 0), (-1, -1), 5),
                ('GRID',         (0, 0), (-1, -1), 0.4, colors.HexColor('#D1D5DB')),
                ('ROWBACKGROUNDS', (0, 1), (-1, -1),
                    [colors.white, colors.HexColor('#F0F7FF')]),
            ]))
            elements.append(t)
        else:
            elements.append(Paragraph('No visits found for the selected filters.', styles['Normal']))

        doc.build(elements)
        buffer.seek(0)

        safe_staff_label = "".join(
            ch if (ch.isalnum() or ch in ('_', '-')) else '_'
            for ch in staff_label.replace(' ', '_')
        ) or 'staff'
        fname = f"doctor_visits_{safe_staff_label}_{start_date or 'all'}_{end_date or 'all'}.pdf"
        response = HttpResponse(buffer.getvalue(), content_type='application/pdf')
        response['Content-Disposition'] = f'attachment; filename="{fname}"'
        return response

    except ImportError:
        return Response({'detail': 'reportlab is not installed on the server.'}, status=500)


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def doctor_visits_report_data(request):
    """
    GET /reports/doctor-visits/
    Returns JSON data for the doctor visits report (used by Flutter to build local PDF).
    Query params: staff_id, start_date, end_date
    """
    user = request.user
    if not (user.is_owner or user.is_supervisor):
        return Response({'detail': 'Permission denied.'}, status=403)

    start_date = request.query_params.get('start_date')
    end_date   = request.query_params.get('end_date')
    staff_ids_str = request.query_params.get('staff_ids') or request.query_params.get('staff_id')
    try:
        staff_ids = [int(s.strip()) for s in staff_ids_str.split(',')] if staff_ids_str else []
    except ValueError:
        return Response({'detail': 'Invalid staff IDs.'}, status=400)
    qs = DoctorVisit.objects.all()
    if not user.is_owner:
        team_ids = list(User.objects.filter(supervisor=user).values_list('id', flat=True)) + [user.id]
        qs = qs.filter(Q(staff_id__in=team_ids) | Q(abm_supervisor=user))
    if staff_ids:
        if not user.is_owner:
            staff_ids = [staff_id for staff_id in staff_ids if staff_id in team_ids]
        qs = qs.filter(Q(staff_id__in=staff_ids) | Q(abm_supervisor_id__in=staff_ids))

    if start_date:
        try:
            sd = datetime.strptime(start_date, '%Y-%m-%d').date()
            sd_dt = timezone.make_aware(datetime.combine(sd, datetime.min.time()))
            qs = qs.filter(visit_time__gte=sd_dt)
        except (ValueError, TypeError):
            pass
    if end_date:
        try:
            ed = datetime.strptime(end_date, '%Y-%m-%d').date()
            ed_dt = timezone.make_aware(datetime.combine(ed, datetime.max.time()))
            qs = qs.filter(visit_time__lte=ed_dt)
        except (ValueError, TypeError):
            pass

    qs = qs.select_related('doctor', 'doctor__hospital', 'staff').prefetch_related('samples_given', 'samples_given__product').order_by('-visit_time', '-id')

    data = []
    unique_doctors = set()
    from .visit_locations import report_location
    for visit in qs:
        unique_doctors.add(visit.doctor_id)
        location_str = report_location(visit)
        
        # Format samples given
        samples = []
        for sg in visit.samples_given.all():
            samples.append(f"{sg.product.name} (x{sg.quantity})")
        sample_details = ", ".join(samples) if samples else "None"
        data.append({
            'doctor_name': visit.doctor.name if visit.doctor else '',
            'hospital_name': visit.doctor.hospital.name if visit.doctor and visit.doctor.hospital else '',
            'specialization': visit.doctor.specialization if visit.doctor else '',
            'staff_name': f"{visit.staff.first_name} {visit.staff.last_name}".strip(),
            'visit_time': visit.visit_time.strftime('%d %b %Y, %I:%M %p') if visit.visit_time else '',
            'location': location_str,
            'location_name': visit.location_name,
            'sample_details': sample_details,
        })

    return Response({
        'total_visits': len(data),
        'unique_doctors': len(unique_doctors),
        'rows': data,
    })


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def expense_report_data(request):
    """
    GET /reports/expenses/
    Returns expense summary per staff.
    Query params: staff_id, start_date, end_date, status
    """
    user = request.user
    if not (user.is_owner or user.is_supervisor):
        return Response({'detail': 'Permission denied.'}, status=403)

    start_date  = request.query_params.get('start_date')
    end_date    = request.query_params.get('end_date')
    status_f    = request.query_params.get('status')
    staff_ids_str = request.query_params.get('staff_ids')
    staff_ids = []
    if staff_ids_str:
        try:
            staff_ids = [int(s.strip()) for s in staff_ids_str.split(',') if s.strip().isdigit()]
        except ValueError:
            pass
    elif request.query_params.get('staff_id'):
        staff_ids = [int(request.query_params.get('staff_id'))]

    qs = ExpenseClaim.objects.all()
    if user.role != 'owner':
        qs = qs.filter(staff_id__in=visible_staff_ids(user))
    if staff_ids:
        qs = qs.filter(staff_id__in=staff_ids)

    if start_date:
        qs = qs.filter(date__gte=start_date)
    if end_date:
        qs = qs.filter(date__lte=end_date)
    if status_f:
        qs = qs.filter(status=status_f)

    qs = qs.select_related('staff', 'approved_by').prefetch_related('items', 'items__category').order_by('-date', '-created_at')

    data = []
    for claim in qs:
        cats = [item.category.name for item in claim.items.all() if item.category]
        cat_str = ", ".join(list(dict.fromkeys(cats))) if cats else "General"
        data.append({
            'id': claim.id,
            'date': claim.date.strftime('%Y-%m-%d') if claim.date else (claim.created_at.strftime('%Y-%m-%d') if claim.created_at else ''),
            'created_at': claim.created_at.strftime('%Y-%m-%d') if claim.created_at else '',
            'staff_name': claim.staff.get_full_name() or claim.staff.username,
            'category_name': cat_str,
            'remarks': claim.remarks,
            'description': '\n'.join(f'{item.category.name if item.category else "Expense"}: {item.description}' for item in claim.items.all() if item.description),
            'amount': float(claim.total_amount),
            'calculated_amount': float(claim.total_amount),
            'status': claim.get_status_display() or claim.status.capitalize(),
            'approved_by_name': claim.approved_by.get_full_name() if claim.approved_by else '-',
        })

    return Response({
        'total_claims': qs.count(),
        'total_amount': float(qs.aggregate(t=Sum('total_amount'))['t'] or 0),
        'rows': data,
    })

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
@throttle_classes([ExportRateThrottle])
def export_expense_slips_zip(request):
    """
    GET /reports/expenses/zip/
    Generates individual Reimbursement Slip PDFs for each staff member,
    packages them into a ZIP archive, and streams it for download.
    """
    import io
    import zipfile
    import calendar
    from django.http import HttpResponse

    user = request.user
    if not (user.is_owner or user.is_supervisor):
        return Response({'detail': 'Permission denied.'}, status=403)

    start_date = request.query_params.get('start_date')
    end_date = request.query_params.get('end_date')
    month = request.query_params.get('month')
    year = request.query_params.get('year')
    status_f = request.query_params.get('status')
    staff_ids_str = request.query_params.get('staff_ids')
    
    staff_ids = []
    if staff_ids_str:
        try:
            staff_ids = [int(s.strip()) for s in staff_ids_str.split(',') if s.strip().isdigit()]
        except ValueError:
            pass
    elif request.query_params.get('staff_id'):
        staff_ids = [int(request.query_params.get('staff_id'))]

    period_title = "Expense Slips"
    if month and year:
        try:
            m = int(month)
            y = int(year)
            month_name = calendar.month_name[m]
            period_title = f"{month_name} {y}"
            last_day = calendar.monthrange(y, m)[1]
            start_date = f"{y}-{m:02d}-01"
            end_date = f"{y}-{m:02d}-{last_day:02d}"
        except ValueError:
            pass
    elif start_date and end_date:
        period_title = f"{start_date} to {end_date}"

    qs = ExpenseClaim.objects.all()
    if user.role != 'owner':
        qs = qs.filter(staff_id__in=visible_staff_ids(user))
    if staff_ids:
        qs = qs.filter(staff_id__in=staff_ids)

    if start_date:
        qs = qs.filter(date__gte=start_date)
    if end_date:
        qs = qs.filter(date__lte=end_date)
    if status_f:
        qs = qs.filter(status=status_f)

    qs = qs.select_related('staff', 'approved_by').prefetch_related('items', 'items__category').order_by('staff', 'date')

    claims_by_staff = {}
    for claim in qs:
        claims_by_staff.setdefault(claim.staff, []).append(claim)

    if not claims_by_staff:
        return Response({'detail': 'No expense claims found for the selected filter.'}, status=404)

    try:
        import html
        from reportlab.lib.pagesizes import A4
        from reportlab.lib import colors
        from reportlab.platypus import SimpleDocTemplate, Table, TableStyle, Paragraph, Spacer
        from reportlab.lib.styles import getSampleStyleSheet, ParagraphStyle
        from reportlab.lib.units import mm

        zip_buffer = io.BytesIO()
        with zipfile.ZipFile(zip_buffer, 'w', zipfile.ZIP_DEFLATED) as zip_file:
            for staff, claims_list in claims_by_staff.items():
                pdf_buffer = io.BytesIO()
                doc = SimpleDocTemplate(
                    pdf_buffer,
                    pagesize=A4,
                    topMargin=15 * mm,
                    bottomMargin=15 * mm,
                    leftMargin=15 * mm,
                    rightMargin=15 * mm,
                )
                styles = getSampleStyleSheet()

                title_style = ParagraphStyle(
                    'SlipTitle',
                    parent=styles['Heading2'],
                    alignment=1,
                    fontName='Helvetica-Bold',
                    fontSize=14,
                    leading=16,
                    textColor=colors.HexColor('#1E293B'),
                )
                hdr_company = ParagraphStyle(
                    'CompanyHdr',
                    parent=styles['Normal'],
                    alignment=2,
                    fontName='Helvetica-Bold',
                    fontSize=12,
                    textColor=colors.HexColor('#0F172A'),
                )

                elements = []

                elements.append(Paragraph(escape(settings.COMPANY_NAME), hdr_company))
                elements.append(Spacer(1, 10))

                elements.append(Paragraph(f'Reimbursement Slip ({html.escape(period_title)})', title_style))
                elements.append(Spacer(1, 12))

                reviewers = set()
                for c in claims_list:
                    if c.approved_by:
                        reviewers.add(c.approved_by.get_full_name() or c.approved_by.username)
                reviewer_str = ', '.join(reviewers) if reviewers else 'Admin'
                
                staff_code = staff.employee_id or f"AD{staff.id:03d}"
                staff_name = staff.get_full_name() or staff.username

                statuses = {c.status for c in claims_list}
                overall_status = 'Approved' if statuses == {'approved'} else ('Mixed' if len(statuses) > 1 else list(statuses)[0].capitalize())

                summary_data = [
                    [
                        Paragraph(f'<b>Staff ID:</b> {html.escape(str(staff_code))}', styles['Normal']),
                        Paragraph(f'<b>Status:</b> {html.escape(str(overall_status))}', styles['Normal']),
                    ],
                    [
                        Paragraph(f'<b>Staff Name:</b> {html.escape(str(staff_name))}', styles['Normal']),
                        Paragraph(f'<b>Reviewed By:</b> {html.escape(str(reviewer_str))}', styles['Normal']),
                    ],
                ]
                t_summary = Table(summary_data, colWidths=[260, 260])
                t_summary.setStyle(TableStyle([
                    ('BACKGROUND', (0, 0), (-1, -1), colors.HexColor('#F8FAFC')),
                    ('BOX', (0, 0), (-1, -1), 0.5, colors.HexColor('#CBD5E1')),
                    ('INNERGRID', (0, 0), (-1, -1), 0.5, colors.HexColor('#E2E8F0')),
                    ('TOPPADDING', (0, 0), (-1, -1), 6),
                    ('BOTTOMPADDING', (0, 0), (-1, -1), 6),
                    ('LEFTPADDING', (0, 0), (-1, -1), 8),
                    ('RIGHTPADDING', (0, 0), (-1, -1), 8),
                ]))
                elements.append(t_summary)
                elements.append(Spacer(1, 14))

                items_table_data = [[
                    Paragraph('<b>S.No</b>', styles['Normal']),
                    Paragraph('<b>Claim ID</b>', styles['Normal']),
                    Paragraph('<b>Expense Type</b>', styles['Normal']),
                    Paragraph('<b>Expense Date</b>', styles['Normal']),
                    Paragraph('<b>Approved Amount</b>', styles['Normal']),
                    Paragraph('<b>Status</b>', styles['Normal']),
                    Paragraph('<b>Remarks</b>', styles['Normal']),
                ]]

                s_no = 1
                total_approved_sum = 0
                for c in claims_list:
                    c_date_str = c.date.strftime('%d %b %y') if c.date else ''
                    c_status = c.status.capitalize()
                    c_items = list(c.items.all())

                    if not c_items:
                        items_table_data.append([
                            str(s_no),
                            f"#{c.id}",
                            "General Expense",
                            c_date_str,
                            f"Rs. {c.total_amount:.2f}",
                            c_status,
                            html.escape(c.remarks or ''),
                        ])
                        total_approved_sum += float(c.total_amount or 0)
                        s_no += 1
                    else:
                        for item in c_items:
                            cat_name = item.category.name if item.category else 'General'
                            item_rem = '\n'.join(filter(None, [item.description, f'Claim note: {c.remarks}' if c.remarks else '']))
                            items_table_data.append([
                                str(s_no),
                                f"#{c.id}",
                                html.escape(cat_name),
                                c_date_str,
                                f"Rs. {item.calculated_amount:.2f}",
                                c_status,
                                html.escape(item_rem),
                            ])
                            total_approved_sum += float(item.calculated_amount or 0)
                            s_no += 1

                t_items = Table(items_table_data, colWidths=[30, 50, 110, 70, 85, 55, 120])
                t_items.setStyle(TableStyle([
                    ('BACKGROUND', (0, 0), (-1, 0), colors.HexColor('#E2E8F0')),
                    ('FONTNAME', (0, 0), (-1, 0), 'Helvetica-Bold'),
                    ('FONTSIZE', (0, 0), (-1, -1), 8),
                    ('GRID', (0, 0), (-1, -1), 0.5, colors.HexColor('#CBD5E1')),
                    ('ROWBACKGROUNDS', (0, 1), (-1, -1), [colors.white, colors.HexColor('#F8FAFC')]),
                    ('ALIGN', (0, 0), (1, -1), 'CENTER'),
                    ('ALIGN', (4, 0), (4, -1), 'RIGHT'),
                    ('VALIGN', (0, 0), (-1, -1), 'MIDDLE'),
                    ('TOPPADDING', (0, 0), (-1, -1), 5),
                    ('BOTTOMPADDING', (0, 0), (-1, -1), 5),
                ]))
                elements.append(t_items)
                elements.append(Spacer(1, 10))

                elements.append(Paragraph(
                    f"<b>Total Approved Amount:</b> Rs. {total_approved_sum:,.2f}",
                    ParagraphStyle('TotalHdr', parent=styles['Normal'], alignment=2, fontName='Helvetica-Bold', fontSize=10, textColor=colors.HexColor('#0F172A'))
                ))

                doc.build(elements)

                clean_name = f"{staff.first_name}_{staff.last_name}".strip() or staff.username
                clean_name = "".join(ch for ch in clean_name if ch.isalnum() or ch in ('_', '-'))
                filename = f"Reimbursement_Slip_{clean_name}_{staff_code}.pdf"
                zip_file.writestr(filename, pdf_buffer.getvalue())

        zip_buffer.seek(0)
        filename_zip = f"Expense_Reimbursement_Slips_{period_title.replace(' ', '_')}.zip"
        response = HttpResponse(zip_buffer.getvalue(), content_type='application/zip')
        response['Content-Disposition'] = f'attachment; filename="{filename_zip}"'
        return response
    except Exception as e:
        import logging
        logging.getLogger(__name__).exception("Error building expense slips ZIP: %s", e)
        return Response({'detail': 'Unable to generate expense slips archive. Please try again.'}, status=500)


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def salary_report_data(request):
    """"
    GET /reports/salary/
    Returns salary summary per staff for a given month/year.
    Query params: staff_id, month, year
    """
    user = request.user
    if user.role != 'owner':
        return Response({'detail': 'Permission denied.'}, status=403)

    
    month    = request.query_params.get('month')
    year     = request.query_params.get('year')

    staff_ids_str = request.query_params.get('staff_ids')
    staff_ids = []
    if staff_ids_str:
        try:
            staff_ids = [int(s.strip()) for s in staff_ids_str.split(',') if s.strip().isdigit()]
        except ValueError:
            pass
    elif request.query_params.get('staff_id'):
        staff_ids = [int(request.query_params.get('staff_id'))]

    qs = MonthlySalary.objects.select_related('staff').all()
    if staff_ids:
        qs = qs.filter(staff_id__in=staff_ids)
    if month:
        qs = qs.filter(month=int(month))
    if year:
        qs = qs.filter(year=int(year))

    # Auto sync
    if month and year:
        staff_qs = User.objects.filter(is_active=True).exclude(role='owner')
        if staff_ids:
            staff_qs = staff_qs.filter(id__in=staff_ids)
        for stf in staff_qs:
            _auto_sync_month_salary(stf, int(month), int(year))

    rows = []
    for s in qs.order_by('staff__first_name'):
        rows.append({
            'staff_name': s.staff.get_full_name(),
            'month': s.month,
            'year': s.year,
            'present_days': s.present_days,
            'working_days': s.working_days,
            'base_salary': float(s.base_salary),
            'calculated_salary': float(s.calculated_salary),
            'total_expenses': float(s.total_expenses),
            'deductions': float(s.deductions),
            'net_salary': float(s.net_salary),
            'status': s.status,
        })

    return Response({
        'total_net_salary': float(qs.aggregate(t=Sum('net_salary'))['t'] or 0),
        'rows': rows,
    })


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def samples_given_report_data(request):
    """
    GET /reports/samples-given/
    Returns sample given & sample requests report data with created date and status filter.
    Query params: staff_ids (or staff_id), start_date, end_date, status (all, given, pending, approved, rejected)
    """
    user = request.user
    if not (user.is_owner or user.is_supervisor):
        return Response({'detail': 'Permission denied.'}, status=403)

    start_date = request.query_params.get('start_date')
    end_date   = request.query_params.get('end_date')
    status_filter = request.query_params.get('status')
    if status_filter:
        status_filter = status_filter.lower().strip()
        if status_filter == 'all':
            status_filter = None

    staff_ids_str = request.query_params.get('staff_ids')
    staff_ids = []
    if staff_ids_str:
        try:
            staff_ids = [int(s.strip()) for s in staff_ids_str.split(',') if s.strip().isdigit()]
        except ValueError:
            pass
    elif request.query_params.get('staff_id'):
        try:
            staff_ids = [int(request.query_params.get('staff_id'))]
        except (ValueError, TypeError):
            pass

    has_staff_filter = bool(staff_ids)
    if user.role != 'owner':
        team_ids = visible_staff_ids(user)
        staff_ids = [sid for sid in staff_ids if sid in team_ids] if has_staff_filter else team_ids
        has_staff_filter = True

    sd_dt = None
    ed_dt = None
    if start_date:
        try:
            sd = datetime.strptime(start_date, '%Y-%m-%d').date()
            sd_dt = timezone.make_aware(datetime.combine(sd, datetime.min.time()))
        except (ValueError, TypeError):
            pass
    if end_date:
        try:
            ed = datetime.strptime(end_date, '%Y-%m-%d').date()
            ed_dt = timezone.make_aware(datetime.combine(ed, datetime.max.time()))
        except (ValueError, TypeError):
            pass

    items = []

    # 1) SampleGivenItem records (Status = 'Given')
    if not status_filter or status_filter in ('given', 'fulfilled'):
        g_qs = SampleGivenItem.objects.all()
        if has_staff_filter:
            g_qs = g_qs.filter(staff_id__in=staff_ids)
        if sd_dt:
            g_qs = g_qs.filter(created_at__gte=sd_dt)
        if ed_dt:
            g_qs = g_qs.filter(created_at__lte=ed_dt)

        g_qs = g_qs.select_related('staff', 'product', 'doctor', 'doctor__hospital')
        for item in g_qs:
            doctor_name = item.doctor.name if item.doctor else ''
            hospital_name = item.doctor.hospital.name if (item.doctor and item.doctor.hospital) else ''
            staff_name = item.staff.get_full_name() if item.staff else ''
            items.append({
                'id': f"g_{item.id}",
                'created_at': item.created_at.isoformat() if item.created_at else '',
                'date': item.created_at.strftime('%Y-%m-%d') if item.created_at else '',
                'staff_name': staff_name,
                'product_name': item.product.name if item.product else '',
                'doctor_name': doctor_name,
                'hospital_name': hospital_name,
                'qty': item.quantity,
                'total_qty': item.quantity,
                'status': 'Given',
                'raw_status': 'fulfilled',
                'type': 'Given',
            })

    # 2) SampleRequest records (Pending, Approved, Rejected, Fulfilled)
    r_qs = SampleRequest.objects.all()
    if has_staff_filter:
        r_qs = r_qs.filter(staff_id__in=staff_ids)
    if sd_dt:
        r_qs = r_qs.filter(created_at__gte=sd_dt)
    if ed_dt:
        r_qs = r_qs.filter(created_at__lte=ed_dt)

    if status_filter:
        if status_filter in ('given', 'fulfilled'):
            r_qs = r_qs.filter(status='fulfilled')
        elif status_filter in ('pending', 'approved', 'rejected'):
            r_qs = r_qs.filter(status=status_filter)

    r_qs = r_qs.select_related('staff', 'product', 'doctor', 'doctor__hospital')
    status_label_map = {
        'pending': 'Pending',
        'approved': 'Approved',
        'rejected': 'Rejected',
        'fulfilled': 'Given',
    }
    for req in r_qs:
        st_label = status_label_map.get(req.status, req.status.capitalize())
        doctor_name = req.doctor.name if req.doctor else ''
        hospital_name = req.doctor.hospital.name if (req.doctor and req.doctor.hospital) else ''
        staff_name = req.staff.get_full_name() if req.staff else ''
        qty = req.quantity_given if (req.status in ('approved', 'fulfilled') and req.quantity_given > 0) else req.quantity_requested
        items.append({
            'id': f"r_{req.id}",
            'created_at': req.created_at.isoformat() if req.created_at else '',
            'date': req.created_at.strftime('%Y-%m-%d') if req.created_at else '',
            'staff_name': staff_name,
            'product_name': req.product.name if req.product else '',
            'doctor_name': doctor_name,
            'hospital_name': hospital_name,
            'qty': qty,
            'total_qty': qty,
            'status': st_label,
            'raw_status': req.status,
            'type': req.get_request_type_display(),
        })

    # Sort all items by created_at descending
    items.sort(key=lambda x: x['created_at'], reverse=True)

    total_qty = sum(item['qty'] for item in items)

    return Response({
        'total_items': len(items),
        'total_quantity': total_qty,
        'rows': items,
    })


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def doctor_list_report_data(request):
    """
    GET /reports/doctor-list/
    Returns full doctor list for PDF report.
    Query params: staff_id
    """
    user = request.user
    if not (user.is_owner or user.is_supervisor):
        return Response({'detail': 'Permission denied.'}, status=403)

    staff_ids_str = request.query_params.get('staff_ids')
    staff_ids = []
    if staff_ids_str:
        try:
            staff_ids = [int(s.strip()) for s in staff_ids_str.split(',') if s.strip().isdigit()]
        except ValueError:
            pass
    elif request.query_params.get('staff_id'):
        staff_ids = [int(request.query_params.get('staff_id'))]

    qs = Doctor.objects.all()
    if user.role != 'owner':
        qs = qs.filter(created_by_id__in=visible_staff_ids(user))
    if staff_ids:
        qs = qs.filter(created_by_id__in=staff_ids)

    qs = qs.select_related('hospital', 'created_by').order_by('name')

    data = []
    for d in qs:
        data.append({
            'name': d.name,
            'hospital_name': d.hospital.name if d.hospital else '',
            'specialization': d.specialization or '',
            'staff_name': d.created_by.get_full_name() if d.created_by else '—',
        })

    return Response({
        'total_doctors': qs.count(),
        'rows': data,
    })




# --- DOCTOR BULK UPLOAD ------------------------------------------------------

@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def doctor_upload(request):
    """POST /doctors/upload/ - Import doctors from a CSV or XLSX file.
    CSV columns: name, phone, hospital, specialization
    XLSX columns: name, phone, hospital, specialization
    Missing hospital -> 'Unspecified Hospital'.
    Missing specialization -> 'Dermatology'.
    """
    import csv
    import openpyxl
    from openpyxl import load_workbook
    from io import BytesIO

    uploaded_file = request.FILES.get('file')
    if not uploaded_file:
        return Response({'detail': 'File is required.'}, status=status.HTTP_400_BAD_REQUEST)

    filename = uploaded_file.name.lower()
    is_csv = filename.endswith('.csv')
    is_xlsx = filename.endswith('.xlsx')
    
    if not (is_csv or is_xlsx):
        return Response({'detail': 'Only CSV and XLSX files are supported.'}, status=status.HTTP_400_BAD_REQUEST)

    try:
        if is_csv:
            decoded = uploaded_file.read().decode('utf-8-sig', errors='ignore').splitlines()
            reader = csv.DictReader(decoded)
            # Normalize header keys
            raw_rows = list(reader)
        else:  # XLSX
            file_bytes = BytesIO(uploaded_file.read())
            workbook = load_workbook(file_bytes)
            sheet = workbook.active
            
            # Get headers from first row
            headers = [cell.value for cell in sheet[1]]
            headers = [str(h).strip() if h else '' for h in headers]
            
            # Read data rows
            raw_rows = []
            for row in sheet.iter_rows(min_row=2, values_only=True):
                row_dict = {headers[i]: (row[i] if row[i] is not None else '') for i in range(len(headers))}
                raw_rows.append(row_dict)
    except Exception:
        logger.exception('Doctor bulk upload failed while reading file')
        return Response({'detail': 'Could not read uploaded CSV or XLSX file. Check the file format and try again.'}, status=status.HTTP_400_BAD_REQUEST)

    if not raw_rows:
        return Response({'detail': 'CSV file is empty or has no data rows.'}, status=status.HTTP_400_BAD_REQUEST)

    # Normalise column names (lowercase, strip spaces)
    def norm(key):
        return key.strip().lower().replace(' ', '_')

    rows = [{norm(k): (v.strip() if v else '') for k, v in row.items()} for row in raw_rows]

    unspecified_hospital, _ = Hospital.objects.get_or_create(
        name='Unspecified Hospital',
        defaults={'address': ''},
    )

    hospital_cache = {h.name.lower(): h for h in Hospital.objects.all()}

    upload_obj = DoctorUpload.objects.create(
        uploaded_by=request.user,
        file=uploaded_file,
        original_filename=uploaded_file.name,
    )

    count = 0
    skipped = 0
    for row in rows:
        name = row.get('name', '') or row.get('doctor_name', '') or row.get('doctor', '')
        if not name:
            skipped += 1
            continue

        hospital_raw = row.get('hospital', '') or row.get('hospital_name', '')
        specialization = row.get('specialization', '') or row.get('specialisation', '') or 'Dermatology'
        phone = row.get('phone', '') or row.get('phone_number', '') or row.get('mobile', '')

        if hospital_raw:
            hospital = hospital_cache.get(hospital_raw.lower())
            if not hospital:
                hospital = Hospital.objects.create(name=hospital_raw, address='')
                hospital_cache[hospital_raw.lower()] = hospital
        else:
            hospital = unspecified_hospital

        if not specialization:
            specialization = 'Dermatology'

        doctor, created = Doctor.objects.get_or_create(
            name=name,
            hospital=hospital,
            created_by=request.user,
            defaults={
                'specialization': specialization,
                'doctor_upload': upload_obj,
            }
        )
        if not created:
            # If it already existed, update upload link if not set
            if not doctor.doctor_upload:
                doctor.doctor_upload = upload_obj
                doctor.save(update_fields=['doctor_upload'])
            count += 1
        else:
            count += 1

    upload_obj.rows_imported = count
    upload_obj.save()

    return Response({
        'detail': f'Successfully imported {count} doctors ({skipped} rows skipped).',
        'upload': DoctorUploadSerializer(upload_obj).data,
    }, status=status.HTTP_201_CREATED)


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def doctor_uploads_list(request):
    """GET /doctors/uploads/ - list doctor bulk uploads."""
    user = request.user
    if user.role == 'owner':
        uploads = DoctorUpload.objects.all()[:50]
    else:
        uploads = DoctorUpload.objects.filter(uploaded_by=user)[:50]
    return Response(DoctorUploadSerializer(uploads, many=True).data)

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def monthly_visit_average_report(request):
    """
    GET /reports/monthly-visit-average/
    Returns the average doctor visits made by each staff member based on their individual working days.
    Query params: month (1-12), year (YYYY)
    """
    user = request.user
    
    # Parse month & year, default to current local month/year
    today = timezone.localdate()
    try:
        month = int(request.query_params.get('month', today.month))
        year = int(request.query_params.get('year', today.year))
        if not (1 <= month <= 12) or not (1 <= year <= 9999):
            raise ValueError()
    except ValueError:
        return Response({'detail': 'Invalid month or year query parameters.'}, status=status.HTTP_400_BAD_REQUEST)

    # Calculate date/datetime ranges for the month
    import calendar
    from datetime import date
    tz = pytz.timezone('Asia/Kolkata')
    
    last_day = calendar.monthrange(year, month)[1]
    
    start_d = date(year, month, 1)
    end_d = date(year, month, last_day)
    
    start_dt = tz.localize(datetime.combine(start_d, datetime.min.time()))
    end_dt = tz.localize(datetime.combine(end_d, datetime.max.time()))

    # Determine visible staff pool
    if user.role == 'owner':
        staff_qs = User.objects.filter(role='staff')
    elif user.is_supervisor:
        subordinate_ids = list(user.subordinates.values_list('id', flat=True))
        staff_qs = User.objects.filter(pk__in=subordinate_ids + [user.id])
    else:
        staff_qs = User.objects.filter(pk=user.id)

    staff_list = list(staff_qs)
    staff_ids = [member.pk for member in staff_list]
    visit_counts = {}
    total_visits_all_staff = 0
    # Group by participant pair to keep one aggregate query and count physical
    # visits once even when both participants are in the visible staff pool.
    visit_groups = DoctorVisit.objects.filter(
        Q(staff_id__in=staff_ids) | Q(abm_supervisor_id__in=staff_ids),
        visit_time__range=(start_dt, end_dt),
    ).order_by().values('staff_id', 'abm_supervisor_id').annotate(total=Count('id'))
    visible_ids = set(staff_ids)
    for group in visit_groups:
        total_visits_all_staff += group['total']
        for participant_id in {group['staff_id'], group['abm_supervisor_id']} & visible_ids:
            visit_counts[participant_id] = visit_counts.get(participant_id, 0) + group['total']
    working_counts = dict(Attendance.objects.filter(
        staff_id__in=staff_ids, date__range=(start_d, end_d),
        attendance_type__in=['present', 'half_day']
    ).order_by().values('staff_id').annotate(total=Count('id')).values_list('staff_id', 'total'))
    
    breakdown = []
    total_working_days_all_staff = 0

    for member in staff_list:
        # Total visits in the month (using timezone-aware range for DateTimeField)
        visits_count = visit_counts.get(member.pk, 0)
        
        # Individual working days (using date range for DateField)
        working_days = working_counts.get(member.pk, 0)
        
        # Calculate individual average
        avg_visits = round(visits_count / working_days, 2) if working_days > 0 else 0.0
        
        breakdown.append({
            'staff_id': member.id,
            'staff_name': member.get_full_name() or member.username,
            'total_visits': visits_count,
            'working_days': working_days,
            'average_visits_per_working_day': avg_visits,
        })
        
        total_working_days_all_staff += working_days

    # Calculate overall stats
    overall_avg_visits_per_working_day = 0.0
    if total_working_days_all_staff > 0:
        overall_avg_visits_per_working_day = round(total_visits_all_staff / total_working_days_all_staff, 2)

    return Response({
        'year': year,
        'month': month,
        'total_visits': total_visits_all_staff,
        'total_staff': len(staff_list),
        'overall_working_days': total_working_days_all_staff,
        'overall_average_visits_per_working_day': overall_avg_visits_per_working_day,
        'staff_breakdown': breakdown,
    })

@api_view(['DELETE'])
@permission_classes([permissions.IsAuthenticated])
def doctor_upload_delete(request, pk):
    """DELETE /doctors/uploads/<pk>/ - Deletes the upload record and optionally the imported doctors+hospitals."""
    try:
        upload = DoctorUpload.objects.get(pk=pk)
    except DoctorUpload.DoesNotExist:
        return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)

    if request.user.role != 'owner' and upload.uploaded_by != request.user:
        return Response({'detail': 'Not authorized.'}, status=status.HTTP_403_FORBIDDEN)


    delete_doctors = request.data.get('delete_doctors', False)
    if delete_doctors and not IsOwnerOrSupervisor().has_permission(request, None):
        return Response({'detail': 'Only owners and supervisors can delete doctors.'},
                        status=status.HTTP_403_FORBIDDEN)
    doctors_deleted = 0
    hospitals_deleted = 0

    if delete_doctors:
        doctors = Doctor.objects.filter(doctor_upload=upload)
        hospital_ids = set(doctors.values_list('hospital_id', flat=True))
        doctors_deleted = doctors.count()
        doctors.delete()
        # Delete hospitals that now have no doctors (skip 'Unspecified Hospital')
        for hosp_id in hospital_ids:
            if hosp_id and not Doctor.objects.filter(hospital_id=hosp_id).exists():
                hosp = Hospital.objects.filter(id=hosp_id).exclude(name='Unspecified Hospital').first()
                if hosp:
                    hosp.delete()
                    hospitals_deleted += 1

    upload.delete()
    return Response({
        'detail': f'Upload record deleted. {doctors_deleted} doctors and {hospitals_deleted} hospitals removed.',
        'doctors_deleted': doctors_deleted,
        'hospitals_deleted': hospitals_deleted,
    }, status=status.HTTP_200_OK)


@api_view(['POST', 'DELETE'])
@permission_classes([IsOwnerOrSupervisor])
def bulk_delete_doctors(request):
    """POST /doctors/bulk-delete/ - Delete selected doctors and their unused hospitals."""

    doctor_ids = request.data.get('doctor_ids', [])
    if not doctor_ids:
        return Response({'detail': 'No doctor IDs provided.'}, status=status.HTTP_400_BAD_REQUEST)

    doctors = Doctor.objects.filter(id__in=doctor_ids)
    user = request.user
    if user.role != 'owner':
        if user.is_supervisor:
            team_ids = list(user.subordinates.values_list('id', flat=True)) + [user.id]
        else:
            team_ids = [user.id]
        doctors = doctors.filter(created_by_id__in=team_ids)
    hospital_ids = set(doctors.values_list('hospital_id', flat=True))
    doctors_deleted = doctors.count()
    doctors.delete()

    hospitals_deleted = 0
    for hosp_id in hospital_ids:
        if hosp_id and not Doctor.objects.filter(hospital_id=hosp_id).exists():
            hosp = Hospital.objects.filter(id=hosp_id).exclude(name='Unspecified Hospital').first()
            if hosp:
                hosp.delete()
                hospitals_deleted += 1

    return Response({
        'detail': f'{doctors_deleted} doctors and {hospitals_deleted} hospitals deleted.',
        'doctors_deleted': doctors_deleted,
        'hospitals_deleted': hospitals_deleted,
    }, status=status.HTTP_200_OK)
