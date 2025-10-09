package clancey.simpleauth.simpleauthflutter;

import android.app.Application;
import android.content.Context;
import android.content.Intent;

import androidx.annotation.NonNull;

import java.util.HashMap;
import java.util.Map;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.EventChannel.EventSink;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.MethodChannel.MethodCallHandler;
import io.flutter.plugin.common.MethodChannel.Result;

/**
 * SimpleAuthFlutterPlugin
 * Updated for Flutter 3.27.4 (v2 embedding)
 */
public class SimpleAuthFlutterPlugin implements FlutterPlugin, ActivityAware, MethodCallHandler, EventChannel.StreamHandler {

  private Context applicationContext;
  private ActivityPluginBinding activityBinding;
  private MethodChannel methodChannel;
  private EventChannel eventChannel;
  private EventSink _eventSink;

  private HashMap<String, WebAuthenticator> authenticators = new HashMap<>();

  // ---------------- FlutterPlugin ----------------
  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    this.applicationContext = binding.getApplicationContext();

    AuthStorage.Context = applicationContext;

    BinaryMessenger messenger = binding.getBinaryMessenger();
    methodChannel = new MethodChannel(messenger, "simple_auth_flutter/showAuthenticator");
    eventChannel = new EventChannel(messenger, "simple_auth_flutter/urlChanged");

    methodChannel.setMethodCallHandler(this);
    eventChannel.setStreamHandler(this);
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    methodChannel.setMethodCallHandler(null);
    methodChannel = null;

    eventChannel.setStreamHandler(null);
    eventChannel = null;

    applicationContext = null;
    _eventSink = null;
  }

  // ---------------- MethodCallHandler ----------------
  @Override
  public void onMethodCall(MethodCall call, Result result) {
    if (call.method.equals("showAuthenticator")) {
      try {
        WebAuthenticator authenticator = new WebAuthenticator(call);
        authenticator.eventSink = _eventSink;
        authenticators.put(authenticator.identifier, authenticator);

        if (authenticator.useEmbeddedBrowser) {
          WebAuthenticatorActivity.presentAuthenticator(applicationContext, authenticator);
        } else {
          CustomTabsAuthenticator.presentAuthenticator(activityBinding.getActivity(), authenticator);
        }

        result.success("success");
      } catch (Exception ex) {
        result.error(ex.getMessage(), ex.getLocalizedMessage(), ex);
      }
    } else if (call.method.equals("completed")) {
      String id = call.argument("identifier");
      WebAuthenticator authenticator = authenticators.get(id);
      if (authenticator != null) {
        authenticator.foundToken();
        authenticators.remove(id);
        authenticator.clearListeners();
      }
      result.success("success");
    } else if (call.method.equals("getValue")) {
      String key = call.argument("key");
      try {
        result.success(AuthStorage.getValue(key));
      } catch (Exception ex) {
        result.error(ex.getMessage(), ex.getLocalizedMessage(), ex);
      }
    } else if (call.method.equals("saveKey")) {
      String key = call.argument("key");
      String value = call.argument("value");
      try {
        AuthStorage.setValue(key, value);
        result.success("success");
      } catch (Exception ex) {
        result.error(ex.getMessage(), ex.getLocalizedMessage(), ex);
      }
    } else if (call.method.equals("getPlatformVersion")) {
      result.success("Android " + android.os.Build.VERSION.RELEASE);
    } else {
      result.notImplemented();
    }
  }

  // ---------------- EventChannel.StreamHandler ----------------
  @Override
  public void onListen(Object arguments, EventSink events) {
    _eventSink = events;
    for (WebAuthenticator auth : authenticators.values()) {
      auth.eventSink = events;
    }
  }

  @Override
  public void onCancel(Object arguments) {
    for (WebAuthenticator auth : authenticators.values()) {
      auth.eventSink = null;
    }
    _eventSink = null;
  }

  // ---------------- ActivityAware ----------------
  @Override
  public void onAttachedToActivity(@NonNull ActivityPluginBinding binding) {
    this.activityBinding = binding;
    Application app = binding.getActivity().getApplication();
    CustomTabsAuthenticator.Setup(app);
  }

  @Override
  public void onDetachedFromActivityForConfigChanges() {
    this.activityBinding = null;
  }

  @Override
  public void onReattachedToActivityForConfigChanges(@NonNull ActivityPluginBinding binding) {
    this.activityBinding = binding;
  }

  @Override
  public void onDetachedFromActivity() {
    this.activityBinding = null;
  }

  // ---------------- OAuth Callback ----------------
  public static void onNewIntent(Intent intent, EventSink eventSink) {
    if (intent != null && intent.getData() != null && eventSink != null) {
      eventSink.success(intent.getData().toString());
    }
  }
}