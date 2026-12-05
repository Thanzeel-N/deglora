package com.example.fieldwork

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterTextureView
import io.flutter.embedding.android.RenderMode

class MainActivity : FlutterActivity() {
    // Use TextureView instead of the default SurfaceView.
    // SurfaceView's BLASTBufferQueue caps at 4 frames (max:2 + 2); on hot
    // restart the old buffers are still held, causing "Can't acquire next
    // buffer" spam and a permanently-frozen splash screen.
    // TextureView avoids this by using a SurfaceTexture whose buffer
    // lifecycle is fully managed by the GPU compositor.
    override fun getRenderMode(): RenderMode = RenderMode.texture
}
