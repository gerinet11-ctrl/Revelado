package com.gerinet11.moon;

import android.content.ContentResolver;
import android.content.ContentValues;
import android.net.Uri;
import android.os.Environment;
import android.provider.MediaStore;
import android.util.Base64;

import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.HashMap;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Guarda en la galería (carpeta «Moon») un archivo que la página envía por trozos, igual que en el iPhone:
 * begin crea un archivo temporal, append le añade cada trozo y finish lo pasa a la galería.
 */
@CapacitorPlugin(name = "MoonSave")
public class MoonSavePlugin extends Plugin {
    private final Map<String, File> files = new HashMap<>();
    private final Map<String, FileOutputStream> outs = new HashMap<>();
    private final Map<String, String> names = new HashMap<>();
    private final ExecutorService io = Executors.newSingleThreadExecutor();

    @PluginMethod
    public void begin(PluginCall call) {
        String name = call.getString("name", "moon");
        String ext = name.contains(".") ? name.substring(name.lastIndexOf('.') + 1) : "bin";
        String id = UUID.randomUUID().toString();
        io.execute(() -> {
            try {
                File f = new File(getContext().getCacheDir(), "moon-" + id + "." + ext);
                outs.put(id, new FileOutputStream(f));
                files.put(id, f);
                names.put(id, name);
                JSObject r = new JSObject(); r.put("id", id); call.resolve(r);
            } catch (Exception e) { call.reject("No se pudo crear el archivo temporal", "failed"); }
        });
    }

    @PluginMethod
    public void append(PluginCall call) {
        String id = call.getString("id"), data = call.getString("data");
        if (id == null || data == null) { call.reject("Faltan datos", "failed"); return; }
        io.execute(() -> {
            FileOutputStream out = outs.get(id);
            if (out == null) { call.reject("Archivo desconocido", "failed"); return; }
            try { out.write(Base64.decode(data, Base64.DEFAULT)); call.resolve(); }
            catch (Exception e) { call.reject("Trozo no válido", "failed"); }
        });
    }

    @PluginMethod
    public void finish(PluginCall call) {
        String id = call.getString("id");
        boolean video = "video".equals(call.getString("kind", "image"));
        if (id == null) { call.reject("Falta el identificador", "failed"); return; }
        io.execute(() -> {
            File f = files.get(id);
            try {
                FileOutputStream out = outs.remove(id);
                if (out != null) out.close();
                if (f == null) { call.reject("Archivo desconocido", "failed"); return; }
                String name = names.get(id);
                String ext = name.contains(".") ? name.substring(name.lastIndexOf('.') + 1).toLowerCase() : (video ? "mp4" : "jpg");
                String mime = video ? (ext.equals("webm") ? "video/webm" : ext.equals("mov") ? "video/quicktime" : "video/mp4")
                                    : (ext.equals("png") ? "image/png" : ext.equals("webp") ? "image/webp" : "image/jpeg");
                ContentResolver cr = getContext().getContentResolver();
                ContentValues v = new ContentValues();
                v.put(MediaStore.MediaColumns.DISPLAY_NAME, name);
                v.put(MediaStore.MediaColumns.MIME_TYPE, mime);
                v.put(MediaStore.MediaColumns.RELATIVE_PATH, (video ? Environment.DIRECTORY_MOVIES : Environment.DIRECTORY_PICTURES) + "/Moon");
                v.put(MediaStore.MediaColumns.IS_PENDING, 1);
                Uri col = video ? MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                                : MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY);
                Uri item = cr.insert(col, v);
                if (item == null) { call.reject("No se pudo guardar en la galería", "failed"); return; }
                try (InputStream in = new FileInputStream(f); OutputStream os = cr.openOutputStream(item)) {
                    byte[] buf = new byte[1 << 16]; int n;
                    while ((n = in.read(buf)) > 0) os.write(buf, 0, n);
                }
                ContentValues done = new ContentValues();
                done.put(MediaStore.MediaColumns.IS_PENDING, 0);
                cr.update(item, done, null, null);
                call.resolve();
            } catch (Exception e) {
                call.reject("No se pudo guardar en la galería: " + e.getMessage(), "failed");
            } finally {
                if (f != null) f.delete();
                files.remove(id); names.remove(id);
            }
        });
    }

    @PluginMethod
    public void cancel(PluginCall call) {
        String id = call.getString("id");
        io.execute(() -> {
            try { FileOutputStream out = outs.remove(id); if (out != null) out.close(); } catch (Exception ignored) {}
            File f = files.remove(id); if (f != null) f.delete();
            names.remove(id);
        });
        call.resolve();
    }
}
