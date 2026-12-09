#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <gio/gio.h>
#include <glib/gstdio.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  gchar* initial_deep_link;
  FlMethodChannel* deep_links_channel;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Registers ~/.local/share/applications/<APPLICATION_ID>.desktop with %u and x-scheme-handler/theaver.
static void ensure_linux_scheme_handler_desktop_entry() {
  const gchar* data_dir = g_get_user_data_dir();
  if (data_dir == nullptr || data_dir[0] == '\0') {
    return;
  }
  g_autofree gchar* exe_path = g_file_read_link("/proc/self/exe", nullptr);
  if (exe_path == nullptr || exe_path[0] == '\0') {
    return;
  }
  g_autofree gchar* apps_dir = g_build_filename(data_dir, "applications", nullptr);
  if (g_mkdir_with_parents(apps_dir, 0755) != 0) {
    return;
  }
  g_autofree gchar* desktop_name = g_strdup_printf("%s.desktop", APPLICATION_ID);
  g_autofree gchar* desktop_path = g_build_filename(apps_dir, desktop_name, nullptr);

  g_autoptr(GKeyFile) key_file = g_key_file_new();
  gboolean loaded = g_key_file_load_from_file(
      key_file, desktop_path,
      static_cast<GKeyFileFlags>(G_KEY_FILE_KEEP_COMMENTS |
                                 G_KEY_FILE_KEEP_TRANSLATIONS),
      nullptr);

  g_autofree gchar* desired_exec = g_strdup_printf("%s %%u", exe_path);
  gboolean needs_save = !loaded;
  if (!loaded) {
    g_key_file_set_string(key_file, "Desktop Entry", "Type", "Application");
    g_key_file_set_string(key_file, "Desktop Entry", "Name", "Theaver");
    g_key_file_set_string(key_file, "Desktop Entry", "Categories",
                          "Network;InstantMessaging;Chat;");
    g_key_file_set_boolean(key_file, "Desktop Entry", "Terminal", FALSE);
    g_key_file_set_string(key_file, "Desktop Entry", "StartupWMClass",
                          APPLICATION_ID);
  }
  g_autofree gchar* existing_exec =
      g_key_file_get_string(key_file, "Desktop Entry", "Exec", nullptr);
  if (g_strcmp0(existing_exec, desired_exec) != 0) {
    g_key_file_set_string(key_file, "Desktop Entry", "Exec", desired_exec);
    needs_save = TRUE;
  }
  g_autofree gchar* existing_mime =
      g_key_file_get_string(key_file, "Desktop Entry", "MimeType", nullptr);
  if (existing_mime == nullptr ||
      g_strstr_len(existing_mime, -1, "x-scheme-handler/theaver;") == nullptr) {
    g_key_file_set_string(key_file, "Desktop Entry", "MimeType",
                          "x-scheme-handler/theaver;");
    needs_save = TRUE;
  }
  if (needs_save) {
    g_key_file_save_to_file(key_file, desktop_path, nullptr);
  }
}

static void deep_links_method_call_cb(FlMethodChannel* channel,
                                      FlMethodCall* method_call,
                                      gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (g_strcmp0(method, "getInitialLink") == 0) {
    if (self->initial_deep_link != nullptr && self->initial_deep_link[0] != '\0') {
      g_autoptr(FlValue) result = fl_value_new_string(self->initial_deep_link);
      g_clear_pointer(&self->initial_deep_link, g_free);
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    } else {
      g_autoptr(FlValue) result = fl_value_new_null();
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    }
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  fl_method_call_respond(method_call, response, nullptr);
}

// Updates user-level Freedesktop hicolor icon and .desktop entry so Wayland
// compositors (GNOME Shell / Ubuntu Dock / KDE Plasma) reflect the chosen icon.
static void update_linux_desktop_icon(const gchar* png_path) {
  if (png_path == nullptr || png_path[0] == '\0') {
    return;
  }

  const gchar* data_dir = g_get_user_data_dir();
  if (data_dir == nullptr || data_dir[0] == '\0') {
    return;
  }

  // 1. Copy icon into ~/.local/share/icons/hicolor/256x256/apps/<app-id>.png
  g_autofree gchar* icon_dir = g_build_filename(
      data_dir, "icons", "hicolor", "256x256", "apps", nullptr);
  if (g_mkdir_with_parents(icon_dir, 0755) == 0) {
    g_autofree gchar* icon_name = g_strdup_printf("%s.png", APPLICATION_ID);
    g_autofree gchar* dst_icon =
        g_build_filename(icon_dir, icon_name, nullptr);
    g_autoptr(GFile) src_file = g_file_new_for_path(png_path);
    g_autoptr(GFile) dst_file = g_file_new_for_path(dst_icon);
    g_file_copy(src_file, dst_file, G_FILE_COPY_OVERWRITE, nullptr, nullptr,
                nullptr, nullptr);
  }

  // 2. Create or update ~/.local/share/applications/<app-id>.desktop
  g_autofree gchar* apps_dir =
      g_build_filename(data_dir, "applications", nullptr);
  if (g_mkdir_with_parents(apps_dir, 0755) == 0) {
    g_autofree gchar* desktop_name =
        g_strdup_printf("%s.desktop", APPLICATION_ID);
    g_autofree gchar* desktop_path =
        g_build_filename(apps_dir, desktop_name, nullptr);

    g_autoptr(GKeyFile) key_file = g_key_file_new();
    gboolean loaded = g_key_file_load_from_file(
        key_file, desktop_path,
        static_cast<GKeyFileFlags>(G_KEY_FILE_KEEP_COMMENTS |
                                   G_KEY_FILE_KEEP_TRANSLATIONS),
        nullptr);
    if (!loaded) {
      g_autofree gchar* exe_path =
          g_file_read_link("/proc/self/exe", nullptr);
      g_key_file_set_string(key_file, "Desktop Entry", "Type", "Application");
      g_key_file_set_string(key_file, "Desktop Entry", "Name", "Theaver");
      if (exe_path != nullptr && exe_path[0] != '\0') {
        g_key_file_set_string(key_file, "Desktop Entry", "Exec", exe_path);
      }
      g_key_file_set_string(key_file, "Desktop Entry", "Categories",
                            "Network;InstantMessaging;Chat;");
      g_key_file_set_boolean(key_file, "Desktop Entry", "Terminal", FALSE);
    }
    g_key_file_set_string(key_file, "Desktop Entry", "Icon", png_path);
    g_key_file_set_string(key_file, "Desktop Entry", "StartupWMClass",
                          APPLICATION_ID);
    g_key_file_save_to_file(key_file, desktop_path, nullptr);
  }

  // 3. Trigger non-blocking icon theme cache refresh if gtk-update-icon-cache exists.
  g_autofree gchar* cache_tool =
      g_find_program_in_path("gtk-update-icon-cache");
  if (cache_tool != nullptr) {
    g_autofree gchar* hicolor_root =
        g_build_filename(data_dir, "icons", "hicolor", nullptr);
    gchar* argv[] = {cache_tool, const_cast<gchar*>("-f"),
                     const_cast<gchar*>("-t"), hicolor_root, nullptr};
    g_spawn_async(nullptr, argv, nullptr, G_SPAWN_DEFAULT, nullptr, nullptr,
                  nullptr, nullptr);
  }
}

// Emits com.canonical.Unity.LauncherEntry.Update D-Bus signal so Ubuntu Dock,
// Dash-to-Dock, KDE Plasma, Cinnamon, and Plank display an unread count badge.
static gboolean update_linux_launcher_badge(gint64 count) {
  g_autoptr(GError) err = nullptr;
  g_autoptr(GDBusConnection) bus =
      g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &err);
  if (bus == nullptr) {
    return FALSE;
  }

  GVariantBuilder props;
  g_variant_builder_init(&props, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&props, "{sv}", "count",
                        g_variant_new_int64(count > 0 ? count : 0));
  g_variant_builder_add(&props, "{sv}", "count-visible",
                        g_variant_new_boolean(count > 0));

  g_autofree gchar* app_uri =
      g_strdup_printf("application://%s.desktop", APPLICATION_ID);
  GVariant* params = g_variant_new("(sa{sv})", app_uri, &props);
  gboolean emitted = g_dbus_connection_emit_signal(
      bus, nullptr, "/app/theaver/messenger",
      "com.canonical.Unity.LauncherEntry", "Update", params, &err);
  return emitted;
}

// Callback for app_icon MethodChannel on Linux GTK (X11 + Wayland).
static void app_icon_method_call_cb(FlMethodChannel* channel,
                                    FlMethodCall* method_call,
                                    gpointer user_data) {
  GtkWindow* window = GTK_WINDOW(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (g_strcmp0(method, "setWindowIcon") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    gboolean updated = FALSE;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* path_val = fl_value_lookup_string(args, "pngPath");
      if (path_val != nullptr &&
          fl_value_get_type(path_val) == FL_VALUE_TYPE_STRING) {
        const gchar* png_path = fl_value_get_string(path_val);
        if (png_path != nullptr && png_path[0] != '\0' && window != nullptr) {
          g_autoptr(GError) err = nullptr;
          gboolean win_ok =
              gtk_window_set_icon_from_file(window, png_path, &err);
          g_clear_error(&err);
          gboolean def_ok =
              gtk_window_set_default_icon_from_file(png_path, &err);
          update_linux_desktop_icon(png_path);
          updated = win_ok || def_ok;
        }
      }
    }
    g_autoptr(FlValue) result = fl_value_new_bool(updated);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "setLauncherBadge") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    gint64 count = 0;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* count_val = fl_value_lookup_string(args, "count");
      if (count_val != nullptr &&
          fl_value_get_type(count_val) == FL_VALUE_TYPE_INT) {
        count = fl_value_get_int(count_val);
      }
    }
    gboolean updated = update_linux_launcher_badge(count);
    g_autoptr(FlValue) result = fl_value_new_bool(updated);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  fl_method_call_respond(method_call, response, nullptr);
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GList* windows = gtk_application_get_windows(GTK_APPLICATION(application));
  if (windows != nullptr && windows->data != nullptr) {
    gtk_window_present(GTK_WINDOW(windows->data));
    return;
  }
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "Theaver");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "Theaver");
  }

  gtk_window_set_default_size(window, 1280, 720);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) app_icon_codec =
      fl_standard_method_codec_new();
  FlMethodChannel* app_icon_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "app.theaver.messenger/app_icon",
      FL_METHOD_CODEC(app_icon_codec));
  fl_method_channel_set_method_call_handler(
      app_icon_channel, app_icon_method_call_cb, window, nullptr);
  g_object_set_data_full(G_OBJECT(window), "app_icon_channel",
                         app_icon_channel, g_object_unref);

  g_autoptr(FlStandardMethodCodec) deep_links_codec =
      fl_standard_method_codec_new();
  g_clear_object(&self->deep_links_channel);
  self->deep_links_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "app.theaver.messenger/deep_links",
      FL_METHOD_CODEC(deep_links_codec));
  fl_method_channel_set_method_call_handler(
      self->deep_links_channel, deep_links_method_call_cb, self, nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::command_line.
static int my_application_command_line(GApplication* application,
                                       GApplicationCommandLine* command_line) {
  MyApplication* self = MY_APPLICATION(application);
  gint argc = 0;
  gchar** argv = g_application_command_line_get_arguments(command_line, &argc);

  const gchar* found_link = nullptr;
  for (gint i = 1; i < argc; ++i) {
    if (argv[i] != nullptr &&
        g_ascii_strncasecmp(argv[i], "theaver://", 10) == 0) {
      found_link = argv[i];
      break;
    }
  }

  GList* windows = gtk_application_get_windows(GTK_APPLICATION(application));
  if (windows != nullptr && windows->data != nullptr) {
    gtk_window_present(GTK_WINDOW(windows->data));
    if (found_link != nullptr && self->deep_links_channel != nullptr) {
      g_autoptr(FlValue) link_val = fl_value_new_string(found_link);
      fl_method_channel_invoke_method(self->deep_links_channel, "onDeepLink",
                                      link_val, nullptr, nullptr, nullptr);
    }
  } else {
    g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
    if (argc > 1) {
      self->dart_entrypoint_arguments = g_strdupv(argv + 1);
    }
    if (found_link != nullptr) {
      g_clear_pointer(&self->initial_deep_link, g_free);
      self->initial_deep_link = g_strdup(found_link);
    }
    g_application_activate(application);
  }

  g_strfreev(argv);
  return 0;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  ensure_linux_scheme_handler_desktop_entry();

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_pointer(&self->initial_deep_link, g_free);
  g_clear_object(&self->deep_links_channel);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->command_line = my_application_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_HANDLES_COMMAND_LINE, nullptr));
}
