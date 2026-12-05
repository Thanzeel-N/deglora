from django.urls import path, include
from rest_framework.routers import DefaultRouter
from rest_framework_simplejwt.views import TokenRefreshView
from . import views
from .field_history import PrescribingViewSet, HandoverViewSet

router = DefaultRouter()
router.register(r'doctor-prescribing', PrescribingViewSet, basename='doctor-prescribing')
router.register(r'staff-handovers', HandoverViewSet, basename='staff-handover')
router.register(r'staff', views.StaffViewSet, basename='staff')
router.register(r'hospitals', views.HospitalViewSet, basename='hospital')
router.register(r'products', views.ProductViewSet, basename='product')
router.register(r'product-visual-aids', views.ProductVisualAidViewSet, basename='product-visual-aid')
router.register(r'doctors', views.DoctorViewSet, basename='doctor')
router.register(r'visits', views.DoctorVisitViewSet, basename='visit')
router.register(r'eod-form-config', views.EndOfDayFormConfigViewSet, basename='eod-form-config')
router.register(r'expense-categories', views.ExpenseCategoryViewSet, basename='expense-category')
router.register(r'scheduled-visits', views.ScheduledVisitViewSet, basename='scheduled-visit')
router.register(r'product-notifications', views.ProductNotificationViewSet, basename='product-notification')

urlpatterns = [
    # Health
    path('health/', views.health_check, name='health-check'),

    # Auth
    path('login/', views.login_view, name='login'),
    path('logout/', views.logout_view, name='logout'),

    path('token/refresh/', TokenRefreshView.as_view(), name='token_refresh'),
    path('me/', views.me_view, name='me'),

    path('update-profile/', views.update_profile_view, name='update-profile'),

    # Staff Approval
    path('pending-staff/', views.pending_staff_list, name='pending-staff'),
    path('approve-staff/<int:staff_id>/', views.approve_staff, name='approve-staff'),

    # Punch
    path('punch-in/', views.punch_in_view, name='punch-in'),
    path('punch-out/', views.punch_out_view, name='punch-out'),
    path('punch-out-manual/<int:staff_id>/<str:date_str>/', views.punch_out_manual_view, name='punch-out-manual'),
    path('active-session/', views.active_session_view, name='active-session'),

    # Close Day
    path('close-day/', views.close_day_view, name='close-day'),

    # Timeline
    path('timeline/<int:staff_id>/<str:date_str>/', views.timeline_view, name='timeline'),

    # Map Timeline
    path('map-timeline/<int:staff_id>/<str:date_str>/', views.map_timeline_view, name='map-timeline'),

    # Location
    path('location-log/', views.location_log_create, name='location-log-create'),
    path('location-log/batch/', views.location_log_batch, name='location-log-batch'),
    path('location-log/<int:staff_id>/<str:date_str>/', views.location_log_by_staff_date, name='location-log-list'),

    # Supervisor Dashboard
    path('supervisor-dashboard/', views.supervisor_dashboard, name='supervisor-dashboard'),

    # Dashboard Stats
    path('dashboard-stats/', views.dashboard_stats, name='dashboard-stats'),
    path('overdue-doctors/', views.overdue_doctors_list, name='overdue-doctors'),

    # Live Locations
    path('live-locations/', views.live_staff_locations, name='live-locations'),

    # Attendance
    path('attendance/', views.attendance_list, name='attendance-list'),
    path('attendance/<int:pk>/action/', views.attendance_action, name='attendance-action'),
    path('attendance/mark/', views.attendance_mark, name='attendance-mark'),
    path('govt-holidays/', views.govt_holiday_list_create, name='govt-holiday-list-create'),
    path('govt-holidays/<int:pk>/', views.govt_holiday_delete, name='govt-holiday-delete'),

    # Leave Applications
    path('leave-applications/', views.leave_application_list, name='leave-application-list'),
    path('leave-applications/create/', views.leave_application_create, name='leave-application-create'),
    path('leave-applications/<int:pk>/action/', views.leave_application_action, name='leave-application-action'),

    # Expense Claims
    path('expense-claims/', views.expense_claim_list, name='expense-claim-list'),
    path('expense-claims/create/', views.expense_claim_create, name='expense-claim-create'),
    path('expense-claims/<int:pk>/', views.expense_claim_detail, name='expense-claim-detail'),
    path('expense-claims/<int:pk>/action/', views.expense_claim_action, name='expense-claim-action'),
    path('expense-claims/<int:pk>/update/', views.expense_claim_update, name='expense-claim-update'),

    # Salary
    path('salary/', views.salary_list, name='salary-list'),
    path('salary/calculate/', views.calculate_salary, name='salary-calculate'),
    path('salary/<int:pk>/finalize/', views.salary_finalize, name='salary-finalize'),

    # Staff management (owner)
    path('staff/<int:staff_id>/update/', views.owner_update_staff, name='owner-update-staff'),

    # Expense Summary
    path('expense-summary/', views.expense_summary, name='expense-summary'),

    # Expense Claims with receipt (multipart)
    path('expense-claims/create-multipart/', views.expense_claim_create_multipart, name='expense-claim-create-multipart'),

    # Doctor Bulk Upload
    path('doctors/upload/', views.doctor_upload, name='doctor-upload'),
    path('doctors/uploads/', views.doctor_uploads_list, name='doctor-uploads-list'),
    path('doctors/uploads/<int:pk>/', views.doctor_upload_delete, name='doctor-upload-delete'),
    path('doctors/bulk-delete/', views.bulk_delete_doctors, name='doctor-bulk-delete'),


    # Staff Visit Report
    path('staff/<int:staff_id>/visit-report/', views.staff_visit_report, name='staff-visit-report'),
    path('staff/<int:staff_id>/visit-report/pdf/', views.staff_visit_report_pdf, name='staff-visit-report-pdf'),

    # Staff Doctors List (supervisor can see staff's doctors)
    path('staff/<int:staff_id>/doctors/', views.staff_doctors_list, name='staff-doctors-list'),

    # Timeline Dates List
    path('staff/<int:staff_id>/timeline-dates/', views.timeline_dates_list, name='timeline-dates-list'),

    # Scheduled Visits
    path('scheduled-visits/today/', views.scheduled_visits_today, name='scheduled-visits-today'),

    # Sample Requests
    path('sample-requests/', views.sample_request_list_create, name='sample-request-list-create'),
    path('sample-requests/summary/', views.sample_request_summary, name='sample-request-summary'),
    path('sample-requests/weekly-draft/', views.sample_request_weekly_draft, name='sample-request-weekly-draft'),
    path('sample-requests/batch-owner-request/', views.sample_request_batch_owner_request, name='sample-request-batch-owner-request'),
    path('sample-requests/<int:pk>/', views.sample_request_detail, name='sample-request-detail'),
    path('sample-requests/<int:pk>/action/', views.sample_request_action, name='sample-request-action'),
    path('sample-requests/weekly-draft/', views.sample_request_weekly_draft, name='sample-request-weekly-draft'),
    path('sample-requests/batch-owner-request/', views.sample_request_batch_owner_request, name='sample-request-batch-owner-request'),

    # Sample Inventory
    path('sample-inventory/', views.sample_inventory_list, name='sample-inventory-list'),
    path('sample-inventory/summary/', views.sample_inventory_summary, name='sample-inventory-summary'),
    path('sample-inventory/all-given-logs/', views.all_given_logs, name='sample-inventory-all-given-logs'),
    path('sample-inventory/product-given-log/<int:product_id>/', views.inventory_product_given_log, name='sample-inventory-product-given-log'),
    path('sample-report/pdf/', views.sample_report_pdf, name='sample-report-pdf'),

    # Doctor Visits Report
    path('reports/doctor-visits/', views.doctor_visits_report_data, name='doctor-visits-report-data'),
    path('reports/doctor-visits/pdf/', views.doctor_visits_report_pdf, name='doctor-visits-report-pdf'),
    path('reports/monthly-visit-average/', views.monthly_visit_average_report, name='monthly-visit-average'),

    # Expense / Salary / Samples Given Reports
    path('reports/expenses/', views.expense_report_data, name='expense-report-data'),
    path('reports/expenses/zip/', views.export_expense_slips_zip, name='expense-slips-zip'),
    path('reports/salary/', views.salary_report_data, name='salary-report-data'),
    path('reports/samples-given/', views.samples_given_report_data, name='samples-given-report-data'),
    path('reports/doctor-list/', views.doctor_list_report_data, name='doctor-list-report-data'),

    # Router URLs
    path('', include(router.urls)),
]
