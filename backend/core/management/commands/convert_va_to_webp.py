from django.core.management.base import BaseCommand
from core.models import Product, ProductVisualAid
from core.utils import convert_image_field_to_webp


class Command(BaseCommand):
    help = 'Convert all existing Product and ProductVisualAid PNG/JPG images into high-quality WebP format and remove old files'

    def handle(self, *args, **options):
        self.stdout.write("Starting conversion of existing visual aids to WebP format...")
        converted_products = 0
        converted_aids = 0

        # 1. Process Product.visual_aid
        products = Product.objects.exclude(visual_aid='').exclude(visual_aid__isnull=True)
        for p in products:
            if p.visual_aid and p.visual_aid.name.lower().endswith(('.png', '.jpg', '.jpeg')):
                new_name, new_file = convert_image_field_to_webp(p.visual_aid)
                if new_file:
                    p.visual_aid.save(new_name, new_file, save=True)
                    converted_products += 1
                    self.stdout.write(self.style.SUCCESS(f"  Converted Product #{p.id} ({p.name}) visual_aid to WebP: {p.visual_aid.name}"))

        # 2. Process ProductVisualAid.image
        v_aids = ProductVisualAid.objects.exclude(image='').exclude(image__isnull=True)
        for va in v_aids:
            if va.image and va.image.name.lower().endswith(('.png', '.jpg', '.jpeg')):
                new_name, new_file = convert_image_field_to_webp(va.image)
                if new_file:
                    va.image.save(new_name, new_file, save=True)
                    converted_aids += 1
                    self.stdout.write(self.style.SUCCESS(f"  Converted VisualAid #{va.id} for {va.product.name} image to WebP: {va.image.name}"))

        self.stdout.write(self.style.SUCCESS(
            f"Successfully converted {converted_products} product main visual aids and {converted_aids} extra visual aids to WebP format!"
        ))
