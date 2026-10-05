from rest_framework.response import Response
from rest_framework.views import APIView

from .selectors import active_districts
from .serializers import DistrictSerializer


class DistrictListView(APIView):
    def get(self, request):
        qs = active_districts(request.user)
        return Response({"results": DistrictSerializer(qs, many=True).data})
