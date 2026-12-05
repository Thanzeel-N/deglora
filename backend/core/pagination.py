from rest_framework.pagination import PageNumberPagination


class UnlimitedPageNumberPagination(PageNumberPagination):
    """Pagination that lets clients set any page_size (default 10000 = effectively all)."""
    page_size_query_param = 'page_size'
    max_page_size = None  # no upper cap


class StandardPageNumberPagination(PageNumberPagination):
    """Standard pagination for low-bandwidth mobile networks (default page_size = 50)."""
    page_size = 50
    page_size_query_param = 'page_size'
    max_page_size = 250

