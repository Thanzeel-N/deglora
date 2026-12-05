from django.contrib import admin
from django.urls import path, include
from django.conf import settings
from django.conf.urls.static import static

admin.site.site_header = settings.COMPANY_NAME
admin.site.site_title = settings.APP_NAME
admin.site.index_title = 'Company administration'

urlpatterns = [
    path('admin/', admin.site.urls),
    path('api/', include('core.urls')),
]

if settings.DEBUG:
    urlpatterns += static(settings.MEDIA_URL, document_root=settings.MEDIA_ROOT)

handler400 = 'core.observability.json_bad_request'
handler403 = 'core.observability.json_permission_denied'
handler404 = 'core.observability.json_not_found'
handler500 = 'core.observability.json_server_error'
