from rest_framework import permissions


class IsOwner(permissions.BasePermission):
    """Only owners can access."""
    def has_permission(self, request, view):
        return request.user.is_authenticated and request.user.role == 'owner'


class IsOwnerOrReadOnly(permissions.BasePermission):
    """Owners can write; authenticated users can read."""
    def has_permission(self, request, view):
        if request.method in permissions.SAFE_METHODS:
            return request.user.is_authenticated
        return request.user.is_authenticated and request.user.role == 'owner'


class IsOwnerOrSupervisor(permissions.BasePermission):
    """Owners and supervisors can access."""
    def has_permission(self, request, view):
        return request.user.is_authenticated and (
            request.user.role == 'owner' or request.user.is_supervisor
        )


class IsOwnerOrStaffSelf(permissions.BasePermission):
    """Owners can access all; staff can only access their own data."""
    def has_permission(self, request, view):
        return request.user.is_authenticated

    def has_object_permission(self, request, view, obj):
        if request.user.role == 'owner':
            return True
        # Supervisors can access their subordinates' data
        if request.user.is_supervisor:
            staff_field = getattr(obj, 'staff', None)
            if staff_field and hasattr(staff_field, 'supervisor'):
                return staff_field.supervisor == request.user or staff_field == request.user
        # Staff can only access their own
        staff_field = getattr(obj, 'staff', getattr(obj, 'user', None))
        return staff_field == request.user
