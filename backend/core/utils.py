import os
import logging
from io import BytesIO
from PIL import Image
from django.core.files.base import ContentFile

logger = logging.getLogger(__name__)


def convert_image_field_to_webp(image_field, quality=95):
    """
    Converts an ImageField containing a PNG, JPG, or JPEG to WebP format without losing quality.
    Deletes the original file and returns (new_filename, ContentFile).
    """
    if not image_field or not image_field.name:
        return None, None

    filename = os.path.basename(image_field.name)
    name, ext = os.path.splitext(filename)
    if ext.lower() not in ['.png', '.jpeg', '.jpg']:
        return None, None  # Already WebP or unsupported format

    try:
        # Read file content safely
        image_bytes = None
        if hasattr(image_field, 'file') and image_field.file:
            try:
                image_field.file.seek(0)
                image_bytes = image_field.file.read()
            except Exception:
                pass

        if not image_bytes and hasattr(image_field, 'path') and image_field.path and os.path.exists(image_field.path):
            with open(image_field.path, 'rb') as f:
                image_bytes = f.read()

        if not image_bytes:
            return None, None

        image = Image.open(BytesIO(image_bytes))

        # Preserve RGBA transparency if present, otherwise RGB
        if image.mode in ('RGBA', 'LA') or (image.mode == 'P' and 'transparency' in image.info):
            image = image.convert('RGBA')
        else:
            image = image.convert('RGB')

        # Save to WebP buffer with high quality (quality=95, method=6 for maximum visual quality)
        buffer = BytesIO()
        image.save(buffer, format='WEBP', quality=quality, method=6)
        buffer.seek(0)

        new_filename = f"{name}.webp"
        new_file = ContentFile(buffer.read(), name=new_filename)

        # Remove old PNG file from disk if it exists
        if hasattr(image_field, 'path') and image_field.path and os.path.exists(image_field.path):
            try:
                os.remove(image_field.path)
            except OSError as e:
                logger.warning(f"Could not remove old file {image_field.path}: {e}")

        return new_filename, new_file
    except Exception as e:
        logger.error(f"Failed to convert image {image_field.name} to WebP: {e}")
        return None, None
