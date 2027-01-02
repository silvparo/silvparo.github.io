import 'dart:async';
import 'package:share_plus/share_plus.dart';
import 'dart:convert';
import 'package:in_app_purchase/in_app_purchase.dart';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform, Factory;
import 'package:flutter/gestures.dart' show EagerGestureRecognizer, OneSequenceGestureRecognizer;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'FoodDate',
      home: Scaffold(resizeToAvoidBottomInset: defaultTargetPlatform != TargetPlatform.iOS, backgroundColor: Colors.white, body: const _AppView()),
    ),
  );
}

// Keep the login layout stable while the native keyboard changes the viewport.
const nativeKeyboardLayout = r'''
<style>
/* Let the iOS web view and modal backdrop extend under the system bars. */
.native-app[data-platform="iOS"] {
  --system-top: env(safe-area-inset-top, 0px);

}
.native-app[data-platform="iOS"] .auth {
  padding-top: var(--system-top);
}
.native-app[data-platform="iOS"] .setup {
  padding-top: calc(24px + var(--system-top));
}
@media (max-width: 760px) {
  .native-app .auth:has(> .auth-footer) {
    min-height: var(--auth-screen-height, 100lvh);
  }
  .native-app body .auth-main:has(#auth-form) {
    padding-block: clamp(20px, calc(var(--auth-screen-height, 100vh) * .05), 48px);
  }
}
</style>
<script>
(() => {
  const root = document.documentElement;
  let height = window.innerHeight;
  let width = window.innerWidth;
  function updateLayoutHeight() {
    const next = window.innerHeight;
    const nextWidth = window.innerWidth;
    const editing = document.activeElement?.matches('input, textarea, select, [contenteditable=true]');
    // A width change indicates rotation or a resized window.
    if (nextWidth !== width || (!editing && next >= height - 80) || next > height) {
      height = next;
      width = nextWidth;
      root.style.setProperty('--auth-screen-height', height + 'px');
    }
  }
  root.style.setProperty('--auth-screen-height', height + 'px');
  window.addEventListener('resize', updateLayoutHeight, {passive:true});
})();
</script>
''';

// Generate the mobile page from the same source used for GitHub Pages.
// Use a local asset origin, never the production website's cookies.
const mobileNotice =
    'Use the same FoodDate account on mobile and web to keep your matches and likes in sync.';

Future<String> mobilePage() async {
  final platform = defaultTargetPlatform.name;
  final icon = await rootBundle.loadString('web/favicon.svg');
  final inlineIcon =
      'data:image/svg+xml;base64,${base64Encode(utf8.encode(icon))}';
  return foodDatePage
      .replaceFirst('</head>', '$nativeKeyboardLayout</head>')
      .replaceFirst(
        'initial-scale=1,viewport-fit=cover',
        'initial-scale=1,minimum-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover',
      )
      .replaceAll(
        '<!--mobile-notice-->',
        '<p class="mobile-notice">$mobileNotice</p>',
      )
      .replaceAll(
        RegExp(
          r'<link rel="(?:icon|shortcut icon|apple-touch-icon|manifest)"[^>]*>',
        ),
        '',
      )
      .replaceAll('src="favicon.svg"', 'src="$inlineIcon"')
      .replaceFirst('<html lang="en">', '<html lang="en" class="native-app" data-platform="$platform">');
}

// WKWebView can report zero CSS safe-area insets when it extends under
// the system bars. Use the actual native insets for layout while keeping
// the web view full-screen so modal backdrops cover those bars too.
String withIosSafeInsets(String html, EdgeInsets insets, double windowHeight) {
  // Keep Discover at its full window height during keyboard dismissal.
  html = html.replaceFirst('</head>', '''
<style>
html.native-app[data-platform="iOS"]:has(#root .deck[data-view="discover"]) {
  --frame-gap:clamp(16px,${windowHeight * .03}px,24px);
}
html.native-app[data-platform="iOS"] #root .deck[data-view="discover"] {
  bottom:auto;
  height:calc(${windowHeight}px - var(--header-height) - var(--footer-height));
  --gutter:${windowHeight <= 799 ? (windowHeight * .02).clamp(12, 16) : 16}px;
}
</style></head>''');
  final sides = <String, double>{
    'top': insets.top,
    'bottom': insets.bottom,
    'left': insets.left,
    'right': insets.right,
  };
  for (final side in sides.entries) {
    final value = '${side.value}px';
    html = html
        .replaceAll('env(safe-area-inset-${side.key}, 0px)', value)
        .replaceAll('env(safe-area-inset-${side.key})', value);
  }
  return html;
}

class _AppView extends StatefulWidget {
  const _AppView();
  @override
  State<_AppView> createState() => _AppViewState();
}

class _AppViewState extends State<_AppView> with WidgetsBindingObserver {
  InAppWebViewController? webView;
  double lastInset = 0;
  static const links = MethodChannel('fooddate/links');

  Future<void> openRewardLink() async {
    if (loading || failed || webView == null || defaultTargetPlatform != TargetPlatform.iOS) return;
    final slug = await links.invokeMethod<String>('take');
    if (slug != null && mounted) {
      await webView?.callAsyncJavaScript(
        functionBody: 'window.receiveRewardLink(slug);',
        arguments: {'slug': slug},
      );
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      links.setMethodCallHandler((call) async {
        if (call.method == 'available') await openRewardLink();
      });
      const MethodChannel('fooddate/store').setMethodCallHandler((call) async {
        if (call.method == 'offerAvailable') {
          await webView?.evaluateJavascript(source: 'window.syncAppleOffer?.()');
        }
      });
    }
  }

  @override
  void didChangeMetrics() {
    if (!mounted || defaultTargetPlatform != TargetPlatform.iOS) return;
    final view = View.of(context);
    final inset = view.viewInsets.bottom / view.devicePixelRatio;
    if (inset == lastInset) return;
    lastInset = inset;
    webView?.evaluateJavascript(
      source: 'window.foodDateKeyboard?.($inset)',
    ).catchError((_) => null);
  }

  StreamSubscription<List<PurchaseDetails>>? playUpdates;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      links.setMethodCallHandler(null);
      const MethodChannel('fooddate/store').setMethodCallHandler(null);
    }
    webView = null;
    playUpdates?.cancel();
    super.dispose();
  }

  void connectPlay(InAppWebViewController controller) {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    final store = InAppPurchase.instance;
    playUpdates?.cancel();
    playUpdates = store.purchaseStream.listen((items) async {
      for (final item in items) {
        if (!mounted) return;
        final url = await controller.getUrl();
        if (url?.scheme != 'https' || url?.host != 'appassets.androidplatform.net') return;
        await controller.callAsyncJavaScript(
          functionBody: 'await window.playResult(status,sku,purchase);',
          arguments: {
            'status': item.status.name,
            'sku': item.productID,
            'purchase': item.verificationData.serverVerificationData,
          },
        );
      }
    });
    controller.addJavaScriptHandler(
      handlerName: 'fooddatePlay',
      callback: (JavaScriptHandlerFunctionData call) async {
        if (!call.isMainFrame || call.origin.scheme != 'https' ||
            call.origin.host != 'appassets.androidplatform.net' ||
            call.args.length != 2) { return false; }
        final sku = call.args.first.toString();
        final owner = call.args.last.toString();
        if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(owner) || !await store.isAvailable()) return false;
        if (sku == 'recover') {
          await store.restorePurchases(applicationUserName: owner);
          return true;
        }
        if (!const {'fooddate_hearts_35','fooddate_hearts_70','fooddate_hearts_140'}.contains(sku)) return false;
        final products = await store.queryProductDetails({sku});
        if (products.productDetails.isEmpty) return false;
        // The server consumes after the durable, idempotent grant.
        return store.buyConsumable(autoConsume: false, purchaseParam: PurchaseParam(
          productDetails: products.productDetails.first, applicationUserName: owner,
        ));
      },
    );
  }
  late final Future<String> page = mobilePage();
  bool loading = true;
  bool failed = false;

  Future<void> revealWhenReady(
    InAppWebViewController controller,
    WebUri? url,
  ) async {
    if (!mounted || !loading || url?.host != 'appassets.androidplatform.net') {
      return;
    }
    try {
      final result = await controller
          .callAsyncJavaScript(
            functionBody: r"""
        const root = document.getElementById('root');
        if (!root) return false;
        if (!root.firstElementChild) {
          await new Promise(resolve => {
            const observer = new MutationObserver(() => {
              if (root.firstElementChild) {
                observer.disconnect();
                resolve();
              }
            });
            observer.observe(root, {childList:true});
          });
        }
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
        return true;
      """,
          )
          .timeout(const Duration(seconds: 30));
      if (mounted && loading) {
        setState(() {
          failed = result?.value != true;
          loading = false;
        });
        await openRewardLink();
      }
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: page,
    builder: (context, snapshot) {
      if (snapshot.hasError || failed) {
        return const Center(
          child: Text('Could not load FoodDate. Please restart the app.'),
        );
      }
      return Stack(
        fit: StackFit.expand,
        children: [
          if (snapshot.hasData)
            SafeArea(
              top: defaultTargetPlatform != TargetPlatform.iOS,
              bottom: defaultTargetPlatform != TargetPlatform.iOS,
              left: defaultTargetPlatform != TargetPlatform.iOS,
              right: defaultTargetPlatform != TargetPlatform.iOS,
              child: InAppWebView(
                gestureRecognizers: {
                  Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
                },
                initialData: InAppWebViewInitialData(
                  data: defaultTargetPlatform == TargetPlatform.iOS
                      ? withIosSafeInsets(snapshot.requireData, MediaQuery.viewPaddingOf(context), MediaQuery.sizeOf(context).height)
                      : snapshot.requireData,
                  baseUrl: WebUri('https://appassets.androidplatform.net/'),
                ),
                initialSettings: InAppWebViewSettings(
                  allowFileAccess: false,
                  disableInputAccessoryView: true,
                  verticalScrollBarEnabled: false,
                  horizontalScrollBarEnabled: false,
                  disallowOverScroll: false,
                  overScrollMode: OverScrollMode.NEVER,
                  contentInsetAdjustmentBehavior:
                      ScrollViewContentInsetAdjustmentBehavior.NEVER,
                  isTextInteractionEnabled: true,
                  disableLongPressContextMenuOnLinks: true,
                  supportZoom: false,
                  builtInZoomControls: false,
                  ignoresViewportScaleLimits: false,
                  minimumZoomScale: 1,
                  maximumZoomScale: 1,
                ),
                onWebViewCreated: (controller) {
                  webView = controller;
                  controller.addJavaScriptHandler(handlerName: 'inviteFriends', callback: (_) async {
                    final size = MediaQuery.sizeOf(context);
                    await SharePlus.instance.share(ShareParams(text: 'Join me on FoodDate! https://fooddate.app/', sharePositionOrigin: Rect.fromCenter(center: size.center(Offset.zero), width: 1, height: 1)));
                  });
                  connectPlay(controller);
                  controller.addJavaScriptHandler(
                    handlerName: 'fooddateStore',
                    callback: (JavaScriptHandlerFunctionData call) async {
                      if (defaultTargetPlatform != TargetPlatform.iOS ||
                          !call.isMainFrame ||
                          call.origin.scheme != 'https' ||
                          call.origin.host != 'appassets.androidplatform.net' ||
                          call.args.length != 2 ||
                          !const ['buy', 'finish', 'recover', 'redeem', 'restore', 'entitlement'].contains(call.args.first)) {
                        return null;
                      }
                      return const MethodChannel('fooddate/store')
                          .invokeMethod<Object?>(call.args.first as String, call.args.last);
                    },
                  );
                  controller.addJavaScriptHandler(
                    handlerName: 'fooddateCatalog',
                    callback: (JavaScriptHandlerFunctionData call) async {
                      if (!call.isMainFrame ||
                          call.origin.scheme != 'https' ||
                          call.origin.host != 'appassets.androidplatform.net' ||
                          call.args.isNotEmpty) {
                        return <String, String>{};
                      }
                      final store = InAppPurchase.instance;
                      if (!await store.isAvailable()) return <String, String>{};
                      final catalog = await store.queryProductDetails({
                        'fooddate_hearts_35',
                        'fooddate_hearts_70',
                        'fooddate_hearts_140',
                        if (defaultTargetPlatform == TargetPlatform.iOS) ...['fooddate_gift_1_2', 'fooddate_gift_1_3', 'fooddate_gift_1_4', 'fooddate_gift_2_3', 'fooddate_gift_2_4', 'fooddate_gift_3_4'],
                      });
                      return {
                        for (final item in catalog.productDetails)
                          item.id: defaultTargetPlatform == TargetPlatform.iOS &&
                                  (item.price.contains(r'$') || item.price.contains('¥')) &&
                                  !item.price.contains(item.currencyCode)
                              ? '${item.currencyCode} ${item.price}'
                              : item.price,
                      };
                    },
                  );
                  controller.addJavaScriptHandler(
                    handlerName: 'fooddateAnalytics',
                    callback: _usageEvent,
                  );
                  controller.addJavaScriptHandler(
                    handlerName: 'fooddateHaptic',
                    callback: (JavaScriptHandlerFunctionData call) async {
                      if (!call.isMainFrame ||
                          call.origin.scheme != 'https' ||
                          call.origin.host != 'appassets.androidplatform.net' ||
                          call.args.length != 1) {
                        return;
                      }
                      switch (call.args.first) {
                        case 'tap':
                        case 'navigation':
                          await HapticFeedback.lightImpact();
                          break;
                        case 'hover':
                          await HapticFeedback.selectionClick();
                          break;
                        case 'threshold':
                          await HapticFeedback.selectionClick();
                          break;
                        case 'pass':
                          await HapticFeedback.lightImpact();
                          break;
                        case 'date':
                          await HapticFeedback.mediumImpact();
                          break;
                      }
                    },
                  );
                  controller.addJavaScriptHandler(
                    handlerName: 'fooddateNotifications',
                    callback: (JavaScriptHandlerFunctionData call) async {
                      if (!call.isMainFrame ||
                          call.origin.scheme != 'https' ||
                          call.origin.host != 'appassets.androidplatform.net' ||
                          call.args.length != 1 ||
                          !const [
                            'status',
                            'enable',
                            'disable',
                          ].contains(call.args.first)) {
                        return 'unavailable';
                      }
                      try {
                        return await const MethodChannel(
                          'fooddate/notifications',
                        ).invokeMethod<String>(call.args.first as String);
                      } on MissingPluginException {
                        return 'unavailable';
                      }
                    },
                  );
                },
                onLoadStop: revealWhenReady,
                onReceivedError: (_, request, error) {
                  if (mounted && request.isForMainFrame == true) {
                    setState(() => failed = true);
                  }
                },
              ),
            ),
          if (loading) const Positioned.fill(child: ColoredBox(color: Colors.white)),
        ],
      );
    },
  );
}

// Shared FoodDate interface. Generate the static website with tool/package_web.sh.
bool _usageOn = false;
Future<void> _setUsage(bool enabled) async {
  if (Firebase.apps.isEmpty) await Firebase.initializeApp();
  final analytics = FirebaseAnalytics.instance;
  if (!enabled) await analytics.setAnalyticsCollectionEnabled(false);
  await analytics.setConsent(
    analyticsStorageConsentGranted: enabled,
    adStorageConsentGranted: false,
    adUserDataConsentGranted: false,
    adPersonalizationSignalsConsentGranted: false,
  );
  if (enabled) await analytics.setAnalyticsCollectionEnabled(true);
  _usageOn = enabled;
}

Future<void> _usageEvent(JavaScriptHandlerFunctionData call) async {
  if (!call.isMainFrame ||
      call.origin.scheme != 'https' ||
      call.origin.host != 'appassets.androidplatform.net' ||
      call.args.length != 2) {
    return;
  }
  final action = call.args.first;
  final screen = call.args.last;
  if (action == 'off') {
    await _setUsage(false);
    return;
  }
  if (action != '' &&
      (!const {
            'discover',
            'likes',
            'matches',
            'profile',
            'settings',
            'edit',
            'chat',
            'dialog',
            'feedback',
          }.contains(screen) ||
          !_usageActions.split(' ').contains(action))) {
    return;
  }
  if (!_usageOn) await _setUsage(true);
  if (action == '') return;
  await FirebaseAnalytics.instance.logEvent(
    name: 'fooddate_click',
    parameters: {
      'action': action as String,
      'screen': screen as String,
      'platform': defaultTargetPlatform == TargetPlatform.iOS
          ? 'ios'
          : 'android',
    },
  );
}

const _usageActions =
    'discover likes matches profile settings edit pass date location clear-location refresh refresh-passes photo-next photo-prev photo choice open-like more-likes back-likes match-chat match-profile open-match close-chat view-match open-date jump-date propose-meetup meetup-response starter premium plan-term buy-premium legal safety blocked block unblock report unmatch confirm-block confirm-unmatch push-toggle password delete-account logout cancel-edit close-dialog submit-setup submit-location submit-chat submit-meetup submit-feedback submit-report submit-password submit-delete field option link button backdrop surface feedback feedback-back';
const foodDatePage =
    r'''
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover,interactive-widget=resizes-visual"><meta name="theme-color" content="#ffffff">
<meta name="application-name" content="FoodDate">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-status-bar-style" content="default">
<meta name="apple-mobile-web-app-title" content="FoodDate">
<link rel="icon" type="image/svg+xml" href="favicon.svg">
<link rel="icon" type="image/png" sizes="48x48" href="favicon-48x48.png">
<link rel="icon" type="image/png" sizes="32x32" href="favicon-32x32.png">
<link rel="icon" type="image/png" sizes="16x16" href="favicon-16x16.png">
<link rel="shortcut icon" href="favicon.ico">
<link rel="apple-touch-icon" sizes="180x180" href="apple-touch-icon.png">
<link rel="manifest" href="site.webmanifest">
<meta property="og:title" content="FoodDate">
<meta property="og:type" content="website">
<meta property="og:image" content="android-chrome-512x512.png">
<meta name="twitter:card" content="summary">
<meta name="twitter:title" content="FoodDate">
<meta name="twitter:image" content="android-chrome-512x512.png"><title>FoodDate</title>
<style>
/* FoodDate foundation. Layout breakpoints only change available space. */
:root{
 --bg:#fff;--paper:#fff;--surface:#f7f7f9;--secondary:#eff1f4;
 --ink:#19191b;--control-ink:#242a34;--muted:#656570;--line:#e7e7ec;
 --berry:#ed2448;--red:var(--berry);--berry-dark:#bd1736;--redlight:#fff0f2;--shadow:none;
 --r:12px;--control-radius:12px;--panel-radius:20px;--action-radius:999px;
 --panel-gap:16px;--page-gap:24px;--action-font:15px;
 --type-caption:14px;--type-body:16px;--type-section:18px;
 --type-heading:clamp(25px,4vw,30px);--type-dialog:clamp(21px,5vw,24px)
}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);-webkit-font-smoothing:antialiased}button,input,select,textarea{font:inherit}button{cursor:pointer}button:disabled{cursor:not-allowed}button:focus-visible,a:focus-visible,input:is([type=checkbox],[type=range],[type=radio]):focus-visible{outline:2px solid var(--red);outline-offset:3px}button{border:0}a{color:inherit}h1,h2,h3,p{margin:0}h1,h2,h3{}h1{font-size:clamp(34px,6vw,53px);line-height:1.03}h2{font-size:29px;line-height:1.1}h3{font-size:19px}p{line-height:1.5}.muted{color:var(--muted)}.small{font-size:13px}.eyebrow{font-size:11px;text-transform:uppercase;font-weight:700;color:var(--red)}.logo{font-size:34px;font-weight:800;color:var(--red);line-height:1;text-decoration:none;white-space:nowrap}.logo span{color:var(--ink)}.top{height:76px;padding:0 max(24px,calc((100vw - 1120px)/2));display:flex;align-items:center;justify-content:space-between;border-bottom:1px solid var(--line);background:var(--bg);position:sticky;top:0;z-index:10}.top .logo{font-size:30px}.nav{display:flex;gap:5px}.nav button{background:transparent;color:var(--muted);padding:12px 17px;border-radius:12px;font-size:14px;display:flex;align-items:center;gap:7px}.nav button.active{background:var(--redlight);color:var(--red);font-weight:700}.nav svg,.icon svg{width:21px;height:21px;stroke:currentColor;fill:none;stroke-width:1.7;stroke-linecap:round;stroke-linejoin:round}.btn{background:var(--red);color:#fff;padding:15px 20px;border-radius:12px;font-weight:700;min-height:50px;display:inline-flex;align-items:center;justify-content:center;gap:8px}.btn.secondary{background:var(--paper);color:var(--ink);border:1px solid var(--line)}.btn.ghost{background:transparent;color:var(--red);padding:10px;min-height:0}.btn.full{width:100%}.field{display:grid;gap:8px;margin:0 0 17px}.field label,.field-label{font-weight:700;font-size:13px}.field input,.field select,.field textarea,.input{width:100%;background:var(--paper);border:1px solid var(--line);border-radius:12px;padding:14px;color:var(--ink);min-height:49px}.grid2{display:grid;grid-template-columns:1fr 1fr;gap:12px}.notice{border:1px solid #e8bcb0;background:var(--redlight);color:#8b2d20;padding:12px 14px;border-radius:12px;font-size:13px;margin:12px 0}.notice:empty{display:none}.auth{min-height:100dvh;display:grid;grid-template-columns:1fr 1fr}.auth-side{background:#ead8c5;display:flex;flex-direction:column;justify-content:space-between;padding:clamp(30px,6vw,84px);position:relative;overflow:hidden}.auth-side:before{content:"";position:absolute;width:440px;height:440px;border:1px solid #ed244833;border-radius:50%;right:-180px;top:-150px;box-shadow:0 0 0 36px #ed24480b,0 0 0 76px #ed244808;pointer-events:none}.auth-illustration{width:100%;max-width:420px;align-self:center;margin:25px 0}.auth-copy{max-width:460px;position:relative}.auth-copy p{margin-top:16px;color:#625348;font-size:17px;max-width:340px}.auth-main{display:grid;place-items:center;padding:36px 24px}.auth-box{width:100%;max-width:390px}.auth-box h2{margin:12px 0 8px;font-size:36px}.auth-box>p{margin-bottom:26px}.tabs{display:flex;background:#eee7df;padding:4px;border-radius:12px;margin:20px 0}.tabs button{width:50%;padding:11px;border-radius:9px;background:transparent;color:var(--muted);font-weight:700}.tabs button.active{background:var(--paper);color:var(--ink);box-shadow:0 1px 5px #00000009}.auth-note{text-align:center;margin-top:17px;font-size:12px;color:var(--muted)}.mobile-logo{display:none}.setup{max-width:720px;margin:auto;padding:35px 24px 120px}.setup-header{display:flex;justify-content:space-between;align-items:center;margin-bottom:22px}.progress{display:flex;gap:6px;margin-bottom:30px}.progress i{height:4px;flex:1;border-radius:4px;background:var(--line)}.progress i.on{background:var(--red)}.setup h1{font-size:36px;margin:8px 0 10px}.setup .intro{margin-bottom:28px;color:var(--muted)}.setup-footer{position:fixed;bottom:0;left:0;right:0;padding:13px 24px calc(13px + env(safe-area-inset-bottom));background:var(--bg);border-top:0;z-index:12}.setup-footer-inner{max-width:672px;margin:auto;display:flex;gap:10px;align-items:center}.setup-footer .btn:last-child{flex:1}.photos{display:grid;grid-template-columns:repeat(3,1fr);gap:10px;margin-bottom:24px}.photo-slot{aspect-ratio:4/5;border:1px dashed #c9bbae;border-radius:15px;position:relative;overflow:hidden;background:#f1ebe2;display:flex;align-items:center;justify-content:center;color:var(--muted);flex-direction:column;gap:7px;font-size:12px;cursor:pointer}.photo-slot img{width:100%;height:100%;object-fit:cover}.photo-slot .replace-photo{position:absolute;top:6px;right:6px;border-radius:20px;background:#fff;color:var(--ink);font-size:12px;padding:7px 9px;font-weight:600;z-index:2}.photo-slot .plus{font-size:28px;font-weight:300}.food-section{padding:19px 0;border-bottom:1px solid var(--line)}.food-section h3{margin-bottom:12px;font-size:17px;}.chips{display:flex;flex-wrap:wrap;gap:8px}.chip{border:1px solid var(--line);border-radius:100px;background:var(--paper);color:var(--ink);font-size:13px;padding:9px 13px;white-space:normal;overflow-wrap:anywhere;max-width:100%;display:inline-flex;align-items:center;gap:6px}.chip.like{background:var(--redlight);border-color:var(--line);color:var(--red);font-weight:700}.chip.dislike{background:var(--redlight);border-color:#e6b5aa;color:var(--red);font-weight:700}.choice{display:flex;gap:8px;flex-wrap:wrap;margin-bottom:18px}.choice button{border:1px solid var(--line);border-radius:12px;padding:13px 15px;background:var(--paper);color:var(--ink);text-align:left}.choice button.selected{border-color:var(--red);background:var(--redlight);color:var(--red);font-weight:700}.custom{display:flex;gap:8px;margin-top:16px}.custom .input{flex:1;min-width:0}.app{max-width:1120px;margin:auto;padding:36px 24px 100px}.app-heading{display:flex;justify-content:space-between;align-items:end;gap:10px;margin-bottom:25px}.app-heading h1{font-size:38px}.discover-layout{display:grid;grid-template-columns:minmax(0,480px) minmax(0,300px);gap:36px;justify-content:center;align-items:start}.side-info{padding:24px;background:#f1ebe2;border-radius:var(--r);margin-top:0}.side-info h3{margin:9px 0}.side-info p{font-size:14px;color:var(--muted)}.side-info .rule{border-top:1px solid #ded3c6;margin:20px 0}.profile-card{background:var(--paper);border:1px solid var(--line);border-radius:24px;overflow:hidden;box-shadow:var(--shadow);touch-action:pan-y;position:relative;transition:transform .17s,opacity .17s}.profile-photo{height:clamp(240px,38vh,350px);position:relative;overflow:hidden;background:#e3c8b4;display:grid;place-items:center}.profile-photo img{width:100%;height:100%;object-fit:cover;object-position:center 36%;position:absolute;inset:0}.avatar-fallback{font-size:70px;color:#fff8;position:absolute;font-weight:700}.photo-dots{position:absolute;top:14px;left:14px;right:14px;display:flex;gap:5px;z-index:2}.photo-dots button{height:4px;background:#ffffff66;flex:1;padding:0;border-radius:4px}.photo-dots button.on{background:white}
.profile-body{padding:23px}.person-title{display:flex;justify-content:space-between;gap:8px;align-items:start}.person-title h2{font-size:31px}.location{font-size:13px;color:var(--muted);margin-top:6px}.compat{color:var(--red);background:var(--redlight);font-size:12px;padding:8px 10px;border-radius:9px;white-space:nowrap;font-weight:700}.food-profile{margin-top:21px}.food-profile h3{font-size:14px;margin-bottom:9px}.food-profile .chip{font-size:12px;padding:7px 10px}.food-profile .chip.shared{outline:1px solid #c65b71}.pay{padding:14px 0 0;border-top:1px solid var(--line);margin-top:19px;font-size:13px;display:flex;align-items:center;justify-content:space-between;gap:10px}.pay strong{text-align:right}.swipe-actions .btn{flex:1;border-radius:14px;min-height:55px}.swipe-actions .btn.secondary{color:var(--muted)}.empty{text-align:center;border:1px dashed var(--line);border-radius:20px;background:var(--paper);padding:48px 25px}.empty .big{font-size:40px;margin-bottom:16px}.empty p{font-size:14px;color:var(--muted);margin:10px auto 20px;max-width:350px}.match-layout{display:grid;grid-template-columns:310px minmax(0,1fr);border:1px solid var(--line);background:var(--paper);border-radius:20px;overflow:hidden;min-height:560px;height:min(70vh,760px)}.match-list{border-right:1px solid var(--line);overflow:auto}.match-list-title{padding:20px;font-size:13px;color:var(--muted);font-weight:700}.match-row{display:flex;width:100%;text-align:left;background:transparent;border:0;padding:15px;align-items:center;gap:12px;color:var(--ink)}.match-row.active{background:var(--redlight)}.avatar{width:52px;height:52px;flex-shrink:0;border-radius:50%;background:#d9bcaa;display:grid;place-items:center;overflow:hidden;color:white;font-weight:700}.avatar img{height:100%;width:100%;object-fit:cover}.match-row .meta{min-width:0;flex:1}.match-row .meta p{white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-size:12px;color:var(--muted);margin-top:4px}.chat{display:flex;flex-direction:column;min-width:0;min-height:0}.chat-head{display:flex;align-items:center;padding:14px 18px;border-bottom:1px solid var(--line);gap:12px}.chat-head .avatar{width:42px;height:42px}.chat-head .chat-name{flex:1}.chat-head .btn{font-size:12px;min-height:0;padding:9px}.chat-body{flex:1;min-height:0;overflow:auto;display:flex;flex-direction:column;gap:10px;padding:22px}.chat-body .starter{color:var(--muted);text-align:center;font-size:13px;padding:16px 5px}.bubble{max-width:82%;align-self:flex-start;border-radius:15px 15px 15px 4px;background:#eee7df;padding:11px 14px;font-size:14px;line-height:1.4;overflow-wrap:anywhere;white-space:pre-wrap}.bubble.mine{align-self:flex-end;color:white;background:var(--red);border-radius:15px 15px 4px 15px}.bubble time{display:block;font-size:10px;opacity:.65;margin-top:4px;text-align:right}.chat-form{padding:14px;display:flex;gap:8px;border-top:0}.chat-form .input{min-width:0;flex:1}.chat-form .btn{padding:0 15px}.back-chat{display:none}.chat-placeholder{margin:auto;text-align:center;padding:25px;color:var(--muted)}.my-profile{max-width:560px;margin:auto}.my-profile .btn{margin-top:14px}.dialog-bg{position:fixed;inset:0;background:#2b211b77;z-index:40;display:grid;place-items:center;padding:24px}.dialog{background:var(--paper);border-radius:24px;padding:29px;text-align:center;max-width:400px;width:100%;box-shadow:var(--shadow)}.dialog .avatar{width:86px;height:86px;margin:0 auto 17px}.dialog h2{margin-bottom:10px}.dialog p{color:var(--muted);margin-bottom:23px}.dialog .btn+.btn{margin-top:8px}.toast{position:fixed;left:50%;bottom:90px;transform:translateX(-50%);background:var(--ink);color:white;border-radius:12px;padding:12px 17px;z-index:60;max-width:90%;font-size:13px;box-shadow:var(--shadow)}.loading{text-align:center;padding:60px;color:var(--muted)}.footer-note{text-align:center;color:var(--muted);font-size:11px;margin-top:23px}.brand-mobile{display:none}
@media(max-width:760px){.auth{display:block}.auth-side{padding:26px 24px 20px;min-height:0}.auth-side .logo{font-size:32px}.auth-illustration{display:none}.auth-copy{margin-top:32px}.auth-copy h1{font-size:36px;max-width:360px}.auth-copy p{font-size:14px;margin-top:10px}.auth-main{padding:28px 24px 40px}.auth-box h2{font-size:28px}.auth-box>p{margin-bottom:16px}.tabs{margin:14px 0 20px}.top{height:62px;padding:0 19px}.nav{position:fixed;bottom:0;left:0;right:0;z-index:20;background:var(--paper);border-top:1px solid var(--line);padding:5px 14px calc(5px + env(safe-area-inset-bottom));justify-content:space-around}.nav button{flex:1;flex-direction:column;gap:4px;font-size:11px;padding:8px 5px}.nav svg{width:23px;height:23px}.app{padding:24px 16px 100px}.app-heading{margin-bottom:19px}.app-heading h1{font-size:31px}.discover-layout{display:block;max-width:480px;margin:auto}.side-info{display:none}.profile-photo{height:clamp(235px,36vh,330px)}.profile-body{padding:19px}.person-title h2{font-size:28px}.food-profile{margin-top:17px}.setup{padding:24px 19px 110px}.setup h1{font-size:32px}.setup-footer{padding-left:19px;padding-right:19px}.match-layout{display:block;min-height:0;height:auto;border-radius:15px}.match-list{border:0}.chat{display:none}.match-layout.open .match-list{display:none}.match-layout.open .chat{display:flex;height:calc(100dvh - 224px);min-height:300px}.back-chat{display:block;background:transparent;color:var(--red);font-size:24px;padding:5px}.chat-head{padding:10px}.chat-body{padding:15px}.chat-head .btn{padding:7px;font-size:11px}.app-heading .small{display:none}.grid2{gap:10px}.compat{font-size:11px}}@media(max-width:350px){.grid2{grid-template-columns:1fr}.person-title{flex-wrap:wrap}.setup .photos{gap:6px}.chat-head .avatar{display:none}}

/* FoodDate identity — crisp typography, white space, one signature red. */

h1,h2,h3{font-weight:700}.eyebrow{color:var(--muted);font-size:12px;text-transform:none;font-weight:500}.logo{font-family:inherit;font-weight:800;color:var(--ink);font-size:32px}.logo .brand-dot{color:var(--red)}
.auth{min-height:100dvh;display:grid;grid-template-columns:1fr;place-items:center;background:white}.auth-main{padding:48px 24px;width:100%;display:grid;place-items:center}.auth-box{max-width:368px;width:100%}.auth-brand{text-align:center;margin-bottom:42px}.auth-brand .logo{font-size:68px;display:inline-block}.auth-brand p{font-size:16px;color:var(--muted);margin-top:9px;}.auth-box .tabs{margin:0 0 26px}.auth-box .field{gap:8px;margin-bottom:16px}.auth-box .auth-note{margin:18px 0 0;font-size:11px;line-height:1.5}.auth-box .btn.secondary{border-color:var(--line)}
.tabs{background:transparent;padding:0;gap:0;border-radius:0;border-bottom:1px solid var(--line);margin:18px 0 24px}.tabs button{background:transparent;border-bottom:2px solid transparent;border-radius:0;color:var(--muted);padding:14px 5px;font-weight:600}.tabs button.active{background:transparent;border-color:var(--red);color:var(--red);box-shadow:none}
.btn{border-radius:7px;min-height:52px;font-weight:600}@media(hover:hover) and (pointer:fine){.btn:hover:not(:disabled){filter:brightness(.96)}}.btn.secondary{background:#fff;border:1px solid #d9d9d9}.btn.ghost{background:transparent}.field label,.field-label{font-weight:600;font-size:13px}.field input,.field select,.field textarea,.input{border-radius:7px;padding:14px;background:#fff;min-height:52px}.field input::placeholder,.input::placeholder{color:#989898}.notice{border-radius:7px}
.top{height:68px;background:#fff;padding:0 max(28px,calc((100vw - 1080px)/2));display:grid;grid-template-columns:1fr auto 1fr;gap:20px}.top .logo{font-size:32px;justify-self:start}.top>.btn,.top>span:last-child:not(.logo){justify-self:end}.top>.btn{grid-column:3}.nav{gap:24px;height:100%;align-items:stretch}.nav button{padding:0 4px;border-radius:0;border-bottom:2px solid transparent;font-size:14px;font-weight:500;gap:8px}.nav button.active{background:none;border-bottom-color:var(--red);color:var(--red);font-weight:600}
.setup{max-width:660px;padding-top:40px}.setup h1{font-size:36px;line-height:1.1}.setup .intro{font-size:14px}.progress{gap:4px;margin-bottom:34px}.progress i{height:3px;border-radius:0}.setup-footer-inner{max-width:612px}.photo-slot{background:#fafafa;border-color:#d4d4d4;border-radius:8px}.choice button{border-radius:7px}.choice button.selected{border-color:var(--red);color:var(--red);background:var(--redlight)}.food-section{padding:22px 0}.food-section h3{font-size:16px;}.chip{border-radius:5px;border-color:#e0e0e0;background:#fff;font-size:14px;padding:10px 12px}.chip.like{background:var(--redlight);border-color:var(--line);color:var(--red);font-weight:500}.chip.dislike{background:#fff3f4;border-color:#f1cbd0;color:var(--berry-dark);font-weight:500}.food-profile .chip.shared{background:var(--red);border-color:var(--red);color:white;outline:none}.food-profile .chip{font-size:13px;padding:8px 11px}
.app{max-width:1080px;padding:36px 24px 80px}.app-heading{max-width:900px;margin:0 auto 24px;align-items:center}.app-heading h1{font-size:32px}.discover-layout{display:block;max-width:900px;margin:auto}.profile-card{display:grid;grid-template-columns:minmax(0,0.92fr) minmax(0,1.08fr);border:1px solid var(--line);border-radius:10px;box-shadow:none;overflow:hidden}.profile-photo{height:100%;min-height:410px;background:#ededed}.profile-photo img{object-position:center 40%}.avatar-fallback{color:#a0a0a0}.profile-body{padding:30px;min-width:0}.person-title{display:flex;align-items:start;flex-wrap:wrap;gap:12px}.person-title h2{font-size:33px;line-height:1.1}.location{font-size:13px;line-height:1.4}.compat{background:var(--redlight);color:var(--red);border-radius:5px;padding:7px 9px;font-weight:600}.food-profile{margin-top:24px}.food-profile h3{font-size:14px;color:var(--ink);font-weight:600;margin-bottom:11px}.pay{font-size:13px;margin-top:24px;padding-top:17px}.swipe-actions .btn{border-radius:7px;font-size:15px;min-height:55px}.swipe-actions .btn.secondary{color:var(--ink)}.footer-note{font-size:12px;margin-top:14px}.empty,.match-layout,.dialog{border-radius:10px}.match-layout{max-width:900px;margin:auto;box-shadow:none}.match-row.active{background:var(--redlight)}.avatar{background:#efefef;color:#888}.bubble{background:#f1f1f1}.bubble.mine{background:var(--red)}.my-profile{max-width:948px}.dialog-bg{background:#0006}.toast{border-radius:7px}
@media(max-width:760px){.auth-main{padding:44px 25px}.auth-brand{margin-bottom:35px}.auth-brand .logo{font-size:60px}.top{height:62px;padding:0 20px;grid-template-columns:1fr auto;gap:12px}.top>.btn{grid-column:2}.top .logo{font-size:29px}.nav{height:auto;gap:0;border-top:1px solid var(--line);padding:0 14px env(safe-area-inset-bottom)}.nav button{padding:10px 5px 9px;border-bottom:0;border-top:2px solid transparent;gap:5px;font-size:11px}.nav button.active{border-top-color:var(--red);border-bottom:0}.app{padding:23px 16px 104px}.app-heading{margin-bottom:18px}.app-heading h1{font-size:28px}.discover-layout{max-width:480px}.profile-card{display:block}.profile-photo{height:clamp(240px,37dvh,340px);min-height:0}.profile-body{padding:19px}.person-title h2{font-size:29px}.food-profile{margin-top:20px}.pay{margin-top:19px}.swipe-actions .btn{min-height:51px}.setup{padding:26px 20px 110px}.setup h1{font-size:32px}.my-profile{max-width:512px}.match-layout.open .chat{height:calc(100dvh - 192px)}.auth-box .auth-note{font-size:11px}}
@media(max-width:350px){.auth-brand .logo{font-size:52px}.person-title{gap:7px}}
.food-textarea{resize:vertical;min-height:170px;line-height:1.6}.food-textarea::placeholder{color:#989898}.food-description{font-size:17px;line-height:1.55;white-space:pre-wrap;overflow-wrap:anywhere}

/* Refined layout and photo gallery */

body{overflow-x:hidden} .top{height:72px} .app{max-width:1000px;padding-top:32px}.app-heading,.discover-layout,.match-layout{max-width:850px}.app-heading{margin-bottom:20px}.app-heading h1{font-size:29px;}.nav button{min-height:48px}.nav button:hover{color:var(--ink)}
.profile-card{grid-template-columns:minmax(0,1fr) minmax(0,1fr);border-radius:12px;touch-action:pan-y;isolation:isolate}.profile-photo{height:100%;min-height:440px;display:block;background:#eeeeee;touch-action:pan-y;user-select:none;-webkit-user-select:none;overflow:hidden;cursor:pointer}.profile-photo:active{cursor:pointer}.photo-track{position:absolute;inset:0}.photo-slide[aria-hidden=true]{pointer-events:none}.photo-slide{position:absolute;inset:0;min-width:0;height:100%;display:grid;place-items:center;overflow:hidden}.profile-photo img{position:absolute;inset:0;object-position:center 40%;pointer-events:none;user-select:none;-webkit-user-drag:none}.photo-dots{top:0;left:0;right:0;gap:5px;padding:8px 12px 14px;background:linear-gradient(#0006,transparent);z-index:3}.photo-dots button{height:25px;position:relative;background:transparent;flex:1;min-width:0}.photo-dots button:after{content:'';position:absolute;left:0;right:0;top:10px;height:3px;border-radius:2px;background:#ffffff65}.photo-dots button.on:after{background:white}.profile-body{padding:28px;display:flex;flex-direction:column;justify-content:center;gap:0;min-height:0}.person-title h2{font-size:35px}.location{margin-top:7px}.food-profile{margin-top:0;padding:20px 0;border-top:1px solid var(--line)}.person-title{padding-bottom:23px}.food-profile h3{font-size:12px;font-weight:600;color:var(--muted);margin-bottom:8px}.food-description{font-size:17px;line-height:1.5;white-space:pre-wrap;overflow-wrap:anywhere}.pay{margin-top:0;padding:17px 0 0;font-size:13px;line-height:1.4}.pay+.pay{margin-top:17px}.swipe-actions .btn{min-height:56px;display:flex;align-items:center;justify-content:center;gap:9px}.swipe-actions svg{width:21px;height:21px;stroke:currentColor;fill:none;stroke-width:1.8;stroke-linecap:round;stroke-linejoin:round}@media(hover:hover) and (pointer:fine){.swipe-actions .secondary:hover{background:#f5f5f5}}.footer-note{margin-top:12px}.my-profile{max-width:898px}.profile-page-actions{display:grid;grid-template-columns:1fr 1fr;gap:10px;margin-top:14px}.profile-page-actions .btn{margin:0}.food-textarea{min-height:130px;line-height:1.55}.field textarea{resize:vertical}.field input,.field textarea,.field select{font-size:16px}.setup .intro{margin-bottom:25px}.setup .field label{font-size:14px}.photo-slot{border-radius:10px}.chat-head .btn.ghost{color:var(--muted)}.chat-head .btn.ghost:hover{color:var(--red)}.chat-form .btn svg{width:21px;height:21px;stroke:currentColor;fill:none;stroke-width:1.7;stroke-linecap:round;stroke-linejoin:round}.empty{padding:42px 24px}
@media(max-width:760px){.top{height:60px;padding:0 18px}.top .logo{font-size:31px}.nav{padding:0 10px env(safe-area-inset-bottom);height:calc(62px + env(safe-area-inset-bottom));align-items:stretch}.nav button{min-height:60px}.app{padding:19px 16px calc(86px + env(safe-area-inset-bottom))}.app-heading{margin-bottom:14px}.app-heading h1{font-size:27px}.discover-layout,.my-profile{max-width:480px}.profile-card{display:block;border-radius:12px}.profile-photo{height:clamp(260px,45dvh,420px);min-height:0}.profile-body{padding:19px}.person-title{padding-bottom:18px}.person-title h2{font-size:29px}.food-profile{padding:15px 0;margin:0}.food-description{font-size:16px}.pay{padding-top:14px;margin:0}.swipe-actions .btn{min-height:50px}.footer-note{display:none}.setup{padding:25px 20px 118px}.setup h1{font-size:31px}.setup-footer{padding:12px 20px calc(12px + env(safe-area-inset-bottom))}.match-layout.open .chat{height:calc(100dvh - 175px - env(safe-area-inset-bottom));min-height:260px}.chat-head{gap:8px}.chat-head .chat-name{min-width:0}.chat-form{padding:10px}.chat-form .input{font-size:16px}.toast{bottom:calc(145px + env(safe-area-inset-bottom))}}
@media(prefers-reduced-motion:reduce){.photo-track,.profile-card{transition:none!important}}


.logo{color:var(--red)}.settings{max-width:620px;margin:auto}.settings-group{margin:26px 0}.settings-group h2{font-size:13px;color:var(--muted);font-weight:600;margin-bottom:8px}.setting-row{display:flex;justify-content:space-between;align-items:center;gap:12px;text-align:left;background:#fff;width:100%;padding:17px 2px;min-height:54px;border-bottom:0;color:var(--ink);font-size:15px}.setting-row + .setting-row{border-top:1px solid var(--line)}.dialog .setting-row + .btn.full{margin-top:var(--space-4)}.setting-row:hover{color:var(--red)}.setting-row.danger{color:var(--red)}.setting-row span:last-child{color:var(--muted)}.safety-link{font-size:13px;font-weight:600;background:transparent;color:var(--muted);padding:10px 4px}.legal-links{display:flex;justify-content:center;flex-wrap:wrap;gap:12px;margin-top:16px}.consent{display:flex;align-items:flex-start;gap:9px;font-size:13px;line-height:1.5;margin:15px 0}.consent input{width:18px;height:18px;flex:none;accent-color:var(--red)}.dialog{max-height:85dvh;overflow:auto;text-align:left}.dialog .btn{margin-top:8px}.dialog h2{margin-bottom:12px}.dialog p{margin:8px 0}.dialog select,.dialog textarea{width:100%;padding:12px;border:1px solid var(--line);border-radius:8px;background:#fff;color:var(--ink)}.dialog textarea{min-height:90px;resize:vertical}.chat-head .safety-link{white-space:nowrap}.settings .muted{line-height:1.5}

.meetup-toolbar{padding:10px 16px;border-top:0;display:flex;align-items:center;justify-content:space-between;gap:10px;background:var(--paper)}.meetup-toolbar button{display:inline-flex;align-items:center;gap:8px;color:var(--red);background:transparent;font-weight:700;font-size:13px;padding:7px 0}.meetup-toolbar svg,.meetup-card svg{width:19px;height:19px;fill:none;stroke:currentColor;stroke-width:1.7;stroke-linecap:round;stroke-linejoin:round}.meetup-card{border:1px solid var(--line);border-radius:12px;background:var(--paper);align-self:flex-start;width:min(100%,380px);overflow:hidden;color:var(--ink);flex-shrink:0}.meetup-card.mine{align-self:flex-end}.meetup-card-head{display:flex;justify-content:space-between;align-items:center;gap:10px;padding:13px 15px;border-bottom:1px solid var(--line);font-size:13px;font-weight:700}.meetup-card-head span:first-child{display:flex;align-items:center;gap:7px}.meetup-state{font-size:11px;font-weight:700;color:var(--muted);background:#f2f2f2;border-radius:5px;padding:5px 7px;text-align:center}.meetup-state.pending{color:#80500e;background:#fff2d9}.meetup-state.accepted{color:var(--berry-dark);background:var(--redlight)}.meetup-details{padding:15px;display:grid;gap:13px}.meetup-details div{display:grid;gap:4px;overflow-wrap:anywhere}.meetup-details small{font-size:11px;color:var(--muted)}.meetup-details strong{font-size:15px;line-height:1.3;white-space:pre-wrap}.meetup-details p{font-size:12px;color:var(--muted);line-height:1.4}.meetup-actions{padding:0 15px 14px;display:flex;flex-wrap:wrap;gap:8px}.meetup-actions button{flex:1;min-height:40px;padding:9px;font-size:12px}.meetup-card time{display:block;padding:0 15px 12px;font-size:10px;color:var(--muted);text-align:right}.meetup-form-note{font-size:12px;color:var(--muted);margin-bottom:15px}.meetup-toolbar .small{font-size:11px}.meetup-form input{min-width:0}.meetup-form .grid2{grid-template-columns:minmax(0,1fr) minmax(0,1fr)}
/* Compact inline consent: legal links must not inherit toolbar button spacing. */
.consent{display:flex;align-items:flex-start;gap:10px;margin:16px 0;font-size:13px;line-height:1.5;font-weight:400;text-align:left}
.consent input[type="checkbox"]{appearance:auto;-webkit-appearance:auto;flex:0 0 18px;width:18px;height:18px;min-height:0;margin:1px 0 0;padding:0;accent-color:var(--red);cursor:pointer}
.consent>span{flex:1;min-width:0;line-height:inherit}
.consent label{font:inherit;cursor:pointer}
.consent .safety-link{display:inline;padding:0;margin:0;border:0;border-radius:0;background:none;min-height:0;min-width:0;font:inherit;font-weight:600;line-height:inherit;color:var(--ink);text-decoration:none;vertical-align:baseline}
.consent .safety-link:hover{color:var(--red)}

/* UI refresh: consistent component sizes and an independent photo navigator. */

body{font-size:15px;line-height:1.45}h1,h2,h3{}.logo{font-weight:800}.icon{display:inline-flex;align-items:center;justify-content:center;flex:none}.btn{min-height:46px;padding:11px 17px;border-radius:9px;font-size:14px;line-height:1.35}.btn.ghost{padding:8px 10px}.btn.secondary{border-color:#dedee3}.field{gap:7px;margin-bottom:16px}.field input,.field select,.field textarea,.input{min-height:46px;padding:11px 13px;border-radius:9px;border-color:#dedee3}.field label,.field-label{font-size:13px;color:var(--ink)}.field .food-textarea{min-height:116px}.choice button{border-radius:9px;padding:11px 15px}.choice button.selected{box-shadow:inset 0 0 0 1px var(--red)}
.top{height:66px;padding-inline:max(24px,calc((100vw - 960px)/2));gap:24px}.top .logo{font-size:28px}.nav{gap:28px}.nav button{font-size:13px;gap:7px;min-height:0}.nav svg{width:19px;height:19px}
.app{max-width:1008px;padding:30px 24px 64px}.app-heading,.discover-layout,.match-layout{max-width:960px}.app-heading{margin-bottom:20px}.app-heading h1{font-size:26px;line-height:1.2}.discover-layout{max-width:960px}.profile-card{display:grid;grid-template-columns:minmax(0, .93fr) minmax(0, 1fr);gap:38px;border:0;border-radius:0;overflow:visible;align-items:start;box-shadow:none;background:transparent}.profile-visual{min-width:0;touch-action:pan-y;position:relative}.profile-photo{height:auto;min-height:0;aspect-ratio:4/4.65;border-radius:14px;background:#f1f0ef;overflow:hidden;isolation:isolate}.profile-photo img{object-position:center 42%}.photo-track{position:absolute}.photo-slide{background:#f1f0ef}.avatar-fallback{display:flex;align-items:center;justify-content:center;flex-direction:column;gap:9px;font-weight:500;color:#747078;font-size:13px;inset:0;position:absolute}.avatar-fallback svg{height:34px;width:34px;stroke:currentColor;fill:none;stroke-width:1.4}.gallery-nav{display:flex;align-items:center;justify-content:space-between;gap:10px;margin-top:8px;min-height:42px}@media(hover:hover) and (pointer:fine){}.gallery-nav .photo-dots{position:static;display:flex;justify-content:center;gap:3px;flex:1;padding:0;background:none;z-index:auto}.gallery-nav .photo-dots button,.gallery-nav .photo-dots button.on{width:28px;height:38px;flex:0 0 28px;min-height:0;padding:0;border:0;background:transparent;box-shadow:none;border-radius:0;position:relative}.gallery-nav .photo-dots button:after{left:4px;right:4px;top:17px;height:4px;background:#d7d7dc;border-radius:4px}.gallery-nav .photo-dots button.on:after{background:var(--red)}.sr-only{position:absolute;width:1px;height:1px;padding:0;margin:-1px;overflow:hidden;clip:rect(0,0,0,0);white-space:nowrap;border:0}
.profile-body{padding:5px 0 0;display:block;min-width:0;min-height:0}.person-title{padding:0 0 24px;gap:12px;flex-wrap:nowrap;align-items:flex-start}.person-title h2{font-size:38px;line-height:1.12;font-weight:700;overflow-wrap:anywhere}.location{font-size:13px;margin-top:8px;display:flex;align-items:center;gap:5px;flex-wrap:wrap;line-height:1.4}.location svg{width:15px;height:15px}.profile-options{flex:none;width:42px;height:42px;padding:0;background:#f5f5f6;border:1px solid #eeeef0;border-radius:50%;display:grid;place-items:center;color:var(--ink)}@media(hover:hover) and (pointer:fine){.profile-options:hover{background:transparent}}.profile-options svg{width:21px;height:21px;fill:currentColor}.food-profile{border-top:1px solid var(--line);padding:21px 0;margin:0}.food-profile h3{font-size:13px;font-weight:600;color:var(--muted);margin-bottom:8px;}.food-description{font-size:17px;line-height:1.5;}.pay{margin:0;padding:17px 0;border-top:1px solid var(--line);font-size:13px;align-items:flex-start}.pay strong{font-weight:600}.pay+.pay{margin:0}.swipe-actions .btn{min-height:48px;border-radius:10px;font-size:14px;line-height:1.2;padding:10px 14px}.swipe-actions svg{width:19px;height:19px}.swipe-actions .secondary{color:var(--ink)}.my-profile{max-width:1008px}.profile-page-actions{margin-top:20px;max-width:100%;grid-template-columns:1fr 1fr}.empty{padding:48px 22px;border:1px solid var(--line);border-radius:14px}.empty .big{font-size:32px;color:var(--red)}.empty h2{font-size:23px}.auth-box{max-width:360px}.auth-brand .logo{font-size:48px}.auth-brand{margin-bottom:30px}.auth-brand p{font-size:15px}.tabs{margin:12px 0 21px}.tabs button{font-size:14px;min-height:42px}.auth-note{font-size:12px;line-height:1.45}.legal-links{gap:14px;margin-top:10px}.legal-links .safety-link{font-size:12px;padding:8px 0}.setup{max-width:600px;padding-top:28px}.setup h1{font-size:30px}.setup .intro{margin-bottom:22px}.setup-footer-inner{max-width:552px}.setup-footer{padding-top:10px;padding-bottom:calc(10px + env(safe-area-inset-bottom))}.progress{margin-bottom:26px}.photo-slot{border-radius:10px}.settings{max-width:640px}.settings-group h2{font-size:12px;margin-bottom:5px}.setting-row{min-height:49px;padding:13px 0;font-size:14px}.match-layout{grid-template-columns:280px minmax(0,1fr);height:min(72vh,730px);min-height:480px;border-radius:14px}.match-list-title{padding:15px 16px;font-size:12px}.match-row{padding:12px 14px;gap:10px}.avatar{position:relative;width:44px;height:44px;background:#f0eff1;color:#66636a;display:grid;place-items:center}.avatar img{position:absolute;inset:0;width:100%;height:100%}.chat-head{padding:12px 16px}.chat-head .safety-link{min-height:42px;padding:8px;font-size:12px}.chat-body{padding:18px;gap:9px}.bubble{font-size:14px;padding:10px 13px}.chat-form{padding:10px 12px}.chat-form .btn{min-width:46px;padding:0}.meetup-toolbar{padding:6px 13px}.meetup-toolbar button{min-height:38px;font-size:13px}.meetup-toolbar .small{display:none}.meetup-card{border-radius:12px}.meetup-card-head{padding:12px 14px}.dialog{border-radius:16px;padding:24px;box-shadow:0 16px 60px #0002}.dialog h2{font-size:24px;line-height:1.2}.dialog p{font-size:14px}.dialog .btn{min-height:44px}.consent .safety-link{min-height:0;padding:0}
@media(min-width:761px){.my-profile .profile-page-actions{max-width:calc((100% - 38px) / 1.93);margin-left:auto;margin-top:-42px;position:relative;z-index:1}.discover-page.has-candidate .profile-body,.my-profile .profile-body{padding-bottom:62px}.discover-page.has-candidate .swipe-actions .btn,.my-profile .profile-page-actions .btn{min-height:46px}.discover-page.has-candidate .profile-card,.my-profile .profile-card{min-height:0}}
@media(max-width:760px){.top{height:58px;padding-inline:18px;gap:10px}.top .logo{font-size:27px}.nav{height:calc(60px + env(safe-area-inset-bottom));padding:0 12px env(safe-area-inset-bottom);gap:0}.nav button{min-height:0;gap:4px;font-size:11px;padding:7px 3px}.nav svg{width:22px;height:22px}.app{padding:18px 16px calc(84px + env(safe-area-inset-bottom));max-width:520px}.app-heading{margin-bottom:14px}.app-heading h1{font-size:23px}.profile-card{display:block;overflow:visible}.profile-photo{width:100%;aspect-ratio:1;height:auto;max-height:none;min-height:0;border-radius:12px}.gallery-nav{margin-top:5px;min-height:38px}.profile-body{padding:14px 1px 0}.person-title{padding-bottom:16px}.person-title h2{font-size:30px}.location{margin-top:6px;font-size:12px}.food-profile{padding:16px 0}.food-description{font-size:16px}.food-profile h3{font-size:12px;margin-bottom:6px}.pay{padding:14px 0;font-size:12px}.profile-options{width:40px;height:40px}.swipe-actions .btn{min-height:46px}.my-profile .profile-page-actions{margin-top:12px}.auth-main{padding:30px 24px}.auth-brand .logo{font-size:45px}.setup{padding:24px 18px 108px}.setup h1{font-size:28px}.setup-footer{padding-inline:18px}.match-layout{display:block;min-height:0;height:auto;max-width:100%}.match-layout.open .chat{height:calc(100dvh - 155px - env(safe-area-inset-bottom));min-height:240px}.match-layout.open{border-radius:12px}.chat-head{padding:9px 11px}.chat-body{padding:12px}.chat-form{padding:9px}.dialog-bg{padding:15px}.dialog{padding:20px}.meetup-form .grid2{gap:8px}}
@media(max-width:350px){.person-title h2{font-size:27px}.nav button{font-size:10px}.meetup-form .grid2{grid-template-columns:1fr}.profile-body .pay{gap:8px}.auth-main{padding-inline:19px}}

@media(min-width:761px){.my-profile .profile-page-actions{max-width:none;margin:20px 0 0;position:static}.discover-page.has-candidate .profile-body,.my-profile .profile-body{padding-bottom:0}.profile-body{align-self:center}}.gallery-nav .photo-count.sr-only{padding:0;bottom:auto;right:auto;background:none;color:inherit}.swipe-actions .btn{width:100%}.profile-visual:focus-visible{outline:2px solid var(--red);outline-offset:4px;border-radius:14px}
@media(min-width:761px){.profile-photo{aspect-ratio:4/4.25;max-height:470px}.profile-body{padding-top:0}.person-title{padding-bottom:20px}.food-profile{padding:19px 0}}@media(max-width:760px){.profile-body{padding-top:10px}.person-title{padding-bottom:13px}.food-profile{padding:12px 0}.pay{padding:12px 0}.gallery-nav{margin-top:4px}.discover-page .app-heading{margin-bottom:12px}}

.single-setup{max-width:560px;padding:32px 24px 48px}.single-setup .setup-header{align-items:center;gap:12px;margin-bottom:26px}.single-setup .setup-header h1{margin:0;line-height:1.15;font-size:30px}.single-setup .setup-header .btn{flex:none}.setup-section{margin:0 0 26px;padding:0 0 26px;border-bottom:1px solid var(--line)}.setup-section h2{font-size:19px;line-height:1.3;font-weight:700;margin:0 0 18px}.setup-section .choice:last-child,.setup-section .field:last-child{margin-bottom:0}.setup-section .photos{margin-bottom:18px}.single-setup .setup-submit{margin-top:4px}.single-setup .notice:empty{display:none}@media(max-width:760px){.single-setup{padding:24px 18px calc(32px + env(safe-area-inset-bottom))}.single-setup .setup-header h1{font-size:26px}.single-setup .setup-header{margin-bottom:24px}.setup-section{margin-bottom:22px;padding-bottom:22px}}
/* Consistent 4px spacing system across the entire application. */
:root{--space-1:4px;--space-2:8px;--space-3:12px;--space-4:16px;--space-5:20px;--space-6:24px;--space-8:32px;--space-10:40px;--gutter:24px;--header-height:72px;--nav-height:64px;--action-height:48px;--decision-height:58px;--bar-inset:var(--space-2);--content-width:960px}
.top{height:var(--header-height);padding-inline:max(var(--gutter),calc((100% - var(--content-width))/2));gap:var(--space-6)}
.nav{gap:var(--space-6)}
.nav button{gap:var(--space-2);padding-inline:var(--space-1)}
.app{max-width:calc(var(--content-width) + 2 * var(--gutter));padding:var(--space-8) var(--gutter) var(--space-10)}
.app-heading,.discover-layout,.match-layout{max-width:var(--content-width);width:100%}
.app-heading{margin:0 auto var(--space-6);gap:var(--space-3)}
.app-heading h1{line-height:1.2}
.btn{min-height:var(--action-height);padding:12px 16px;gap:var(--space-2);line-height:1.25}
.btn.ghost{padding:8px 12px;min-height:40px}
.field{gap:var(--space-2);margin:0 0 var(--space-4);min-width:0}
.field label,.field-label{line-height:1.4}
.field input,.field textarea,.field select,.input{min-height:var(--action-height);padding:12px 16px;line-height:1.4;min-width:0}
.field textarea{min-height:128px}
.grid2{gap:var(--space-3);grid-template-columns:repeat(2,minmax(0,1fr))}
.notice{padding:12px;margin:0 0 16px;line-height:1.5;overflow-wrap:anywhere}
.auth-main{padding:var(--space-10) var(--gutter)}
.auth-box{max-width:360px}
.auth-brand{margin:0 0 var(--space-8)}
.auth-brand p{margin-top:var(--space-2)}
.auth-box .field{margin-bottom:var(--space-4);gap:var(--space-2)}
.auth-box>.btn{margin-top:var(--space-3)}
.auth-box>.btn.ghost{min-height:40px}
.legal-links{gap:var(--space-2) var(--space-4);margin-top:var(--space-4);align-items:center}
.legal-links .safety-link{padding:8px 0;line-height:1.4;text-decoration:none}
.single-setup{max-width:608px;padding:var(--space-8) var(--gutter) var(--space-10)}
.single-setup .setup-header{gap:var(--space-3);margin:0 0 var(--space-8)}
.single-setup .setup-header h1{margin:0}
.single-setup .setup-header .btn{padding:8px 0}
.setup-section{margin:0 0 var(--space-6);padding:0 0 var(--space-6)}
.setup-section h2{margin:0 0 var(--space-4)}
.setup-section .field-label{margin-bottom:var(--space-2)}
.setup-section .photos{gap:var(--space-3);margin-bottom:var(--space-4)}
.photo-slot{gap:var(--space-2)}

.choice{gap:var(--space-2);margin:0 0 var(--space-4)}
.choice button{padding:12px 16px;min-height:44px;line-height:1.25}
.setup-section .choice:last-child,.setup-section .field:last-child{margin-bottom:0}
.consent{margin:0 0 var(--space-6);gap:var(--space-3);line-height:1.5}
.single-setup .setup-submit{margin:0}
.profile-card{gap:var(--space-8)}
.profile-body{align-self:start;padding:0}
.person-title{gap:var(--space-3);padding:0 0 var(--space-5)}
.location{margin-top:var(--space-2);gap:var(--space-1)}
.food-profile{padding:var(--space-4) 0;margin:0}
.food-profile h3{margin-bottom:var(--space-2)}
.food-description{line-height:1.5}
.pay{margin:0;padding:var(--space-4) 0;gap:var(--space-3)}
.gallery-nav{margin-top:var(--space-2);gap:var(--space-2);min-height:44px}

.gallery-nav .photo-dots{gap:var(--space-1)}
.my-profile .profile-page-actions{gap:var(--space-3);margin:var(--space-4) 0 0}
.swipe-actions .btn{min-height:var(--action-height);padding:12px 16px}
.empty{padding:var(--space-10) var(--space-6)}
.empty .big{margin-bottom:var(--space-3)}
.empty p{margin:var(--space-3) auto var(--space-6)}
.empty .btn+.btn{margin-top:var(--space-2)}

.settings-group{margin:0 0 var(--space-8)}
.settings-group:last-child{margin-bottom:0}
.settings-group h2{margin:0 0 var(--space-2);line-height:1.5}
.settings-group>p{padding:0 0 var(--space-3);overflow-wrap:anywhere}
.usage-control{display:flex;gap:12px;align-items:center;min-height:48px;font-weight:600;cursor:pointer}
.usage-control input{width:20px;height:20px;accent-color:var(--red);margin:0}
#apple-code-form .input{width:100%;font-size:16px;margin-top:0}
.reward-content #apple-code-form{display:grid;gap:20px;padding-top:4px}
.reward-content #apple-code-form > :is(input,p,button){margin:0!important}
.reward-content #apple-code-form > p,.reward-content > p{font-size:15px;color:var(--muted);line-height:1.5;margin:4px 0 20px;text-wrap:pretty}
.reward-content{padding:0;overflow-wrap:anywhere}
#reward-history summary{padding:16px 0 0;cursor:pointer;color:var(--muted)}
.double-likes{margin:0 0 16px;text-align:left}
.dialog .web-plans{margin:20px 0 0}
body .dialog :is(.heart-shop,.web-plans) h3{text-align:left;color:var(--ink);font-weight:750;line-height:1.3;display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:4px;margin:0 0 12px;font-size:17px}
.dialog .web-plans h3 strong{display:inline-flex;gap:6px;align-items:center;font-weight:inherit}
.dialog .web-plans h3 svg{width:20px;height:20px;color:var(--berry)}
.dialog .web-plans h3 span{font-size:14px;color:var(--muted);font-weight:600}
body .dialog .btn.full.shop-action{display:flex;align-items:center;justify-content:center;gap:8px;width:100%;height:auto;min-height:52px;border-radius:14px;padding:12px;font-size:16px;font-weight:700;line-height:1.3;font-variant-numeric:tabular-nums}
body .dialog .btn.full.shop-action:enabled{background:var(--berry);color:white}
body .dialog .btn.full.shop-action:enabled:active{background:var(--berry-dark)}
body .dialog .btn.full.shop-action:disabled{background:var(--secondary);color:var(--muted);opacity:1}
.dialog .double-likes>div button{color:var(--muted);font-size:13px}
.double-likes p{font-size:14px;color:var(--muted);line-height:1.4;margin:8px 0 12px}
.double-likes>div{display:flex;justify-content:space-between;gap:8px}
.double-likes>div button{font-size:14px;color:var(--red);min-height:44px;background:transparent;border:0;padding:0}
#reward-history{font-size:14px;line-height:1.45}
#reward-history article{background:#f6f6f8;padding:14px;border-radius:16px;margin-top:8px}
#reward-history p{margin:4px 0;color:#626272}
#feedback-form textarea{display:block;width:100%;min-height:160px;resize:vertical;margin:10px 0 16px}
.setting-row{padding:var(--space-4) 0;gap:var(--space-3);min-height:52px;line-height:1.4}
.match-list-title{padding:var(--space-4)}
.match-row{gap:var(--space-3);padding:var(--space-3) var(--space-4)}
.match-row .meta p{margin-top:var(--space-1)}
.chat-head{gap:var(--space-3);padding:var(--space-3) var(--space-4)}
.chat-name{min-width:0;overflow-wrap:anywhere}
.chat-name .small{margin-top:var(--space-1)}
.chat-head .safety-link{padding:8px;min-height:40px}
.chat-body{padding:var(--space-4);gap:var(--space-3)}
.chat-body .starter{padding:var(--space-4) var(--space-2)}
.bubble{padding:var(--space-3) var(--space-4)}
.bubble time{margin-top:var(--space-1)}
.chat-form{padding:var(--space-3) var(--space-4);gap:var(--space-2)}
.chat-form .btn{min-width:var(--action-height);min-height:var(--action-height);padding:0}
.meetup-toolbar{padding:var(--space-2) var(--space-4);gap:var(--space-2)}
.meetup-toolbar button{padding:8px 0;min-height:40px}
.meetup-card-head{padding:var(--space-3) var(--space-4);gap:var(--space-2);flex-wrap:wrap}
.meetup-card-head span:first-child{gap:var(--space-2)}
.meetup-details{padding:var(--space-4);gap:var(--space-3)}
.meetup-details div{gap:var(--space-1)}
.meetup-actions{padding:0 var(--space-4) var(--space-3);gap:var(--space-2)}
.meetup-actions button{min-height:44px;padding:8px 12px;margin:0}

.meetup-card time{padding:0 var(--space-4) var(--space-3)}
.dialog-bg{padding:var(--gutter)}
.dialog{padding:var(--space-6);max-height:calc(100dvh - 2 * var(--gutter));overscroll-behavior:none}
.dialog h2{margin:0 0 var(--space-3)}
.dialog p{margin:0 0 var(--space-4);line-height:1.55;overflow-wrap:anywhere}
.dialog .avatar{margin:0 auto var(--space-4)}
.dialog .btn{margin-top:var(--space-2);min-height:44px}
.dialog .btn+.btn{margin-top:var(--space-2)}
.dialog .field{margin-bottom:var(--space-4)}
.dialog .field .btn{margin-top:0}
.dialog .consent{margin:0 0 var(--space-4)}
.meetup-form .grid2{gap:var(--space-3)}
.meetup-form-note{margin-bottom:var(--space-4)}
@media(min-width:761px){.profile-photo{max-height:none;aspect-ratio:4/4.25}.match-layout{height:min(72dvh,730px)}}
@media(max-width:760px){
 :root{--gutter:16px;--header-height:64px}
 .top{padding-inline:var(--gutter);gap:var(--space-3)}
 .nav{gap:0;padding:0 var(--space-2) env(safe-area-inset-bottom);height:calc(var(--nav-height) + env(safe-area-inset-bottom))}
 .nav button{gap:var(--space-1);padding:8px 4px;min-height:0}
 .app{max-width:520px;padding:var(--space-5) var(--gutter) calc(var(--nav-height) + var(--space-6) + env(safe-area-inset-bottom))}
 .app-heading,.discover-page .app-heading{margin-bottom:var(--space-4)}
 .auth-main{padding:var(--space-8) var(--space-6)}
 .single-setup{padding:var(--space-6) var(--gutter) calc(var(--space-8) + env(safe-area-inset-bottom))}
 .single-setup .setup-header{margin-bottom:var(--space-6)}
 .setup-section{padding-bottom:var(--space-6);margin-bottom:var(--space-6)}
 .setup-section .photos{gap:var(--space-2)}
 .choice button{padding:12px}
 .profile-card{display:block}
 .profile-body{padding:var(--space-4) 0 0}
 .person-title{padding-bottom:var(--space-4)}
 .food-profile,.pay{padding:var(--space-3) 0}
 .gallery-nav{margin-top:var(--space-2);min-height:40px}



 .settings-group{margin-bottom:var(--space-6)}
 .chat-head{padding:var(--space-2) var(--space-3);gap:var(--space-2)}
 .back-chat{padding:0 8px;min-width:32px;min-height:44px}
 .chat-body{padding:var(--space-3);gap:var(--space-2)}
 .chat-form{padding:var(--space-2) var(--space-3)}
 .meetup-toolbar{padding:var(--space-1) var(--space-3)}
 .match-layout.open .chat{height:calc(100dvh - var(--header-height) - var(--nav-height) - 86px - env(safe-area-inset-bottom));min-height:240px}
 .dialog{padding:var(--space-5)}
 .meetup-card-head,.meetup-details{padding:var(--space-3)}
 .meetup-actions,.meetup-card time{padding-inline:var(--space-3)}
 .toast{bottom:calc(var(--nav-height) + var(--space-4) + env(safe-area-inset-bottom))}
}
@media(max-width:350px){.grid2,.meetup-form .grid2{grid-template-columns:1fr}.auth-main{padding-inline:var(--space-4)}.dialog{padding:var(--space-4)}.person-title{gap:var(--space-2)}}


.logo{display:inline-flex;align-items:center;gap:8px}.logo .brand-mark{display:block;width:1.15em;height:1.15em;flex:none;object-fit:contain}.logo .brand-name{color:var(--ink)}

/* One shared brand mark, stacked on login and inline in the header. */
.auth-brand .logo{display:inline-flex;flex-direction:column;align-items:center;justify-content:center;gap:8px;line-height:1.06}
.auth-brand .logo .brand-mark{width:88px;height:88px;object-fit:contain}
.top .logo{display:inline-flex;align-items:center;gap:5px}
.top .logo .brand-mark{width:35px;height:35px;object-fit:contain}
@media(max-width:760px){.auth-brand .logo .brand-mark{width:76px;height:76px}.top .logo .brand-mark{width:31px;height:31px}}
.quota-link{color:var(--red);background:var(--redlight);border:0;border-radius:24px;padding:10px 13px;font-size:13px;font-weight:600;line-height:1.25}
.pass-card{padding:22px;margin:0 0 20px;background:#fff5ee;border:1px solid #edd4cb;border-radius:20px;text-align:left}
.pass-card .pass-label{color:var(--red);font-weight:700;font-size:14px}
.pass-card h2{font-size:23px;line-height:1.2;margin:8px 0}
.pass-card p{font-size:14px;line-height:1.5;margin:10px 0;color:var(--ink)}
.pass-card button{margin-top:8px}
.pass-card .pass-label{display:flex;align-items:center;gap:7px;font-size:17px}
.pass-card .pass-label .icon{display:inline-flex}
.pass-card .pass-label svg{fill:currentColor;width:20px;height:20px}
.plus-benefits{list-style:none;padding:0;margin:18px 0 24px}
.plus-benefits li{padding:14px 0}
.plus-benefits li+li{border-top:1px solid var(--line)}
.plus-benefits strong{font-size:17px;line-height:1.4}
.plus-benefits span{display:block;font-size:14px;line-height:1.5;color:#635752;margin-top:4px}
.pass-card .plus-price{border-top:1px solid #edd4cb;padding-top:15px;margin-top:15px}
.pass-card .plus-price strong{font-size:23px}
.pass-card .plus-state{font-size:13px;text-align:center;color:var(--muted);margin-bottom:0}
.pass-card .btn{white-space:normal;height:auto;min-height:46px}
.dialog:has(.pass-card){max-width:435px;padding:14px}
.pass-card .btn:disabled{background:#e5d9d4;color:#695651;cursor:not-allowed;opacity:1;box-shadow:none;transform:none}
.dialog .pass-card{margin-bottom:4px}
.discover-page .app-heading{display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap}
.mobile-notice{margin:16px auto 0;color:var(--muted);font-size:13px;line-height:1.5;max-width:42ch;text-align:center}
.settings .mobile-notice{margin:0 0 24px;text-align:left}
.native-app .auth-brand .brand-name,.native-app .auth-brand p{display:none}
.native-app .auth-brand .logo .brand-mark{width:112px;height:112px}
.password-wrap{position:relative}
.field .password-wrap input{padding-right:72px;width:100%;font-size:16px}
.password-wrap button{position:absolute;right:4px;top:50%;transform:translateY(-50%);background:transparent;color:var(--red);border:0;padding:12px;font-weight:600;font-size:14px}
.status-panel{max-width:560px;margin:0 auto;background:var(--paper);padding:clamp(22px,5vw,42px);text-align:center;border:1px solid var(--line);border-radius:20px}
.status-panel .avatar{width:84px;height:84px;margin:0 auto 20px;font-size:30px}
.status-panel h2{font-size:24px;margin-bottom:12px}
.status-panel p{max-width:37ch;color:var(--muted);line-height:1.55;margin:0 auto 24px}
.status-panel .btn{display:flex;width:100%;justify-content:center;margin-top:10px}
.starter strong{display:block;color:var(--ink);font-size:17px;margin-bottom:6px}
.starter button{display:block;margin:10px auto 0;border:1px solid var(--line);background:var(--paper);border-radius:16px;color:var(--red);font:inherit;font-weight:600;padding:12px 16px;text-align:left;max-width:100%;line-height:1.4}
button:focus-visible{outline:3px solid var(--red);outline-offset:3px}
#overlay .dialog:focus{outline:none}
#overlay .dialog button.close-icon:focus-visible{outline:none}
#overlay .dialog button.close-icon:focus-visible svg{background:var(--redlight);border-radius:50%;box-shadow:0 0 0 4px var(--redlight)}
@media(prefers-reduced-motion:reduce){*,*::before,*::after{transition-duration:0s!important;animation-duration:0s!important;scroll-behavior:auto!important}}
.setup-section .field+.field-label,.setup-section .choice+.field-label{margin-top:var(--space-4)}
.setup-section .choice{display:flex;flex-wrap:wrap;gap:8px}
.setup-section .choice button{white-space:normal;max-width:100%;line-height:1.35}
#birthdate{appearance:none;display:block;box-sizing:border-box;max-width:100%;text-align:left}
#birthdate::-webkit-date-and-time-value{text-align:left}
#age-hint{font-size:13px;line-height:1.4}
html,body,*{scrollbar-width:none!important;scrollbar-gutter:auto}
*::-webkit-scrollbar{display:none!important;width:0!important;height:0!important}
.nav{display:grid;grid-template-columns:repeat(4,minmax(0,1fr))}
.nav button,.nav button.active,.nav button:active{font-weight:600;justify-content:center;transform:none;transition:none}
@media(min-width:761px){.nav{width:432px;gap:8px}}
.presence{display:block;font-size:12px;color:var(--muted);margin-top:5px}
.presence.online{color:var(--berry-dark)}
.location-filter{display:block;color:var(--red);font-weight:600;background:none;padding:6px 0;font-size:13px;text-align:left;overflow-wrap:anywhere}
.secret-likes{display:flex;justify-content:center;gap:12px;margin:22px auto;overflow:hidden;padding:8px}
.secret-likes span{width:88px;height:110px;border-radius:20px;background:radial-gradient(circle at 50% 34%,#d89986 20%,transparent 21%),radial-gradient(ellipse at 50% 110%,#bd655a 46%,#f7dfce 47%);filter:blur(6px)}
.secret-likes span:nth-child(2){filter:blur(6px) hue-rotate(120deg)}
.city-picker{position:relative;min-width:0}
.city-picker:after{content:'';position:absolute;right:18px;top:18px;width:7px;height:7px;border:solid var(--muted);border-width:0 1.5px 1.5px 0;transform:rotate(45deg);pointer-events:none}
.single-setup .city-picker input{padding:12px 42px 12px 16px;line-height:1.4}
.city-picker [role=listbox]{position:absolute;z-index:9;left:0;right:0;top:calc(100% + 4px);background:white;border:1px solid var(--line);border-radius:10px;box-shadow:0 8px 22px #0002;max-height:min(220px,32dvh);overflow-y:auto;overscroll-behavior:none}
.city-picker [role=option]{padding:12px 16px;cursor:pointer;overflow-wrap:anywhere}
.city-picker [aria-selected=true],.city-picker [role=option]:hover{color:var(--red);background:var(--redlight)}
.city-field [role=status]:empty{display:none}.city-retry{color:var(--red);background:none;font-weight:600}
.filters-title,.filters-footer{display:flex;align-items:center;justify-content:space-between;gap:8px}
.filters-title{margin-bottom:16px}.filters-title h2,.filters-title .btn,.filters-footer .btn{margin:0}


#location-form .field{min-width:0;margin-bottom:14px}
#location-form select,#location-form input{min-width:0;width:100%;font-size:16px}
#location-form #city-list{max-height:160px}
@media(max-width:380px){.filters-footer .btn{padding-inline:6px}}
.dates-list{margin:0 0 22px;display:grid;gap:8px}
.dates-list h2{font-size:18px;margin:0 0 4px}
.date-link{display:flex;align-items:center;gap:14px;text-align:left;padding:14px 16px;background:#fff6f4;border:1px solid #f1dcd8;border-radius:16px;color:var(--ink)}
.date-link time{color:var(--red);text-align:center;font-weight:600;font-size:13px;min-width:48px}
.date-link time strong{display:block;font-size:23px}
.date-link .details{flex:1;overflow-wrap:anywhere;min-width:0}
.date-link small{display:block;color:var(--muted);margin-top:4px}
html,body{overscroll-behavior:none}
/* Keep the page as the vertical scroller and isolate stationary controls. */
@supports (overflow:clip){body{overflow-x:clip}}
.top .nav,.app.has-candidate .swipe-actions,.conversation-head.settings-head{will-change:transform}
html{scroll-padding-top:calc(var(--header-height) + 12px)}
#root:has(>.top){padding-top:var(--header-height)}
.top{position:fixed;inset:0 0 auto;z-index:25;background:white;gap:12px}
.header-actions{display:flex;min-width:var(--ui-hit);justify-self:end;align-items:center;gap:8px;white-space:nowrap}
.header-actions .quota-link{display:inline-flex;align-items:center;font-size:13px;padding:8px 12px;font-weight:600;font-variant-numeric:tabular-nums}
.nav,.nav *,.top .logo,.header-actions{-webkit-user-select:none;user-select:none;-webkit-touch-callout:none;-webkit-tap-highlight-color:transparent}
.nav button[aria-current=page],.nav button[aria-current=page]:hover,.nav button[aria-current=page]:focus{color:var(--red);background:transparent}
.nav button[aria-current=page] svg{stroke:var(--red);stroke-width:2}
@media(min-width:761px) and (max-width:915px){.top{grid-template-columns:auto 1fr auto;padding-inline:14px;gap:8px}.top .logo{font-size:23px}.top .nav{width:100%;gap:0}.nav button{font-size:12px;gap:4px}.nav svg{width:16px}.header-actions{gap:0}}
@media(max-width:760px){.top{grid-template-columns:1fr auto;gap:6px;padding-inline:16px 10px}.top .logo{font-size:24px}.header-actions{gap:3px}.header-actions .quota-link{font-size:12px;padding:8px 10px}.nav{background:white}}
@media(max-width:360px){.top .logo{font-size:21px}.top .logo .brand-mark{width:26px;height:26px}.header-actions .quota-link{padding:7px;font-size:11px}}
.discover-page .app-heading{flex-wrap:nowrap;align-items:center;justify-content:space-between}
.location-filter{display:inline-flex;align-items:center;gap:8px;min-height:42px;border-radius:22px;padding:8px 15px;color:var(--ink);border:1px solid #dddde3;background:#fff;font-size:14px;white-space:nowrap}
@media(hover:hover) and (pointer:fine){.location-filter:hover{background:#fafafa}}
.location-filter svg{height:18px;width:18px}
html.modal-open,html.modal-open body{overflow:hidden;overscroll-behavior:none}
html.modal-open body{position:fixed;left:0;right:0;width:100%}
.dialog-bg{overscroll-behavior:none;background:rgba(23,22,29,.42);z-index:60}
.dialog{overscroll-behavior:none;overflow:auto}
.toast{z-index:90}
body select,.dialog select,.field select{appearance:none;-webkit-appearance:none;background:#fff url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='20' height='20' viewBox='0 0 20 20'%3E%3Cpath d='m5 8 5 5 5-5' stroke='%2347444e' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round' fill='none'/%3E%3C/svg%3E") no-repeat right 14px center;padding-right:44px;color:var(--ink);font-size:16px}
input[type=number]{appearance:textfield;-moz-appearance:textfield}
input::-webkit-inner-spin-button,input::-webkit-outer-spin-button{-webkit-appearance:none;margin:0}
.dialog:has(#location-form){
 --filter-inset:clamp(16px,5vw,24px);
 width:100%;max-width:460px;border-radius:22px;
 box-shadow:none;padding:var(--filter-inset) var(--filter-inset) 0
}
.dialog:has(#location-form) .filters-title{margin:-8px -12px 16px 0}
#location-form .filter-group{margin-top:var(--space-5)}
#location-form .filter-group legend{margin-bottom:var(--space-2)}
.filters-title{margin-bottom:var(--space-4)}
.filters-title h2{font-size:23px}
#location-form .city-field{margin-bottom:6px}
#location-form .filter-tip{font-size:13px;color:var(--muted);line-height:1.4;margin:0 0 20px}
.filter-group legend,#location-form .city-field label{font-size:14px;font-weight:600;color:var(--ink)}
.filter-group{border:none;margin:22px 0 0;padding:0;min-width:0}
.filter-group legend{padding:0;margin-bottom:9px}
.filter-group>div{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:8px}
.filter-group:first-of-type>div{grid-template-columns:1.4fr 1fr 1fr}
.filter-group label{display:block;position:relative;cursor:pointer;min-width:0}
:is(#location-form,#meetup-form) .filter-group input{position:absolute;opacity:0;inset:0;height:100%;cursor:pointer;margin:0}
.filter-group span{display:grid;place-items:center;min-height:44px;height:100%;text-align:center;padding:8px 5px;border-radius:11px;border:1px solid #dedee3;font-size:14px;line-height:1.2}
.filter-group input:checked+span{color:var(--berry-dark);background:#fff1f4;border-color:var(--red);font-weight:600}
.filter-group input:focus-visible+span{outline:2px solid var(--ink);outline-offset:1px}

.filters-footer .btn{flex:1;margin:0;padding-inline:6px}
.filters-footer .btn.ghost{color:var(--muted)}

html:not(.native-app) :is(button,a,[role=button],[role=option],label,[data-action]){
 -webkit-tap-highlight-color:transparent;touch-action:manipulation;transition:none
}
html:not(.native-app) .nav button{transition:none}
#location-form h3{font-size:15px;margin:18px 0 10px}
#location-form .filter-group:first-of-type>div{grid-template-columns:repeat(3,minmax(0,1fr))}
#location-form .filters-footer{
 display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:var(--space-3);
 position:sticky;bottom:0;z-index:2;margin:0;padding:var(--space-5) 0 var(--filter-inset);
 border:0;box-shadow:none;background:white
}

#location-form .filters-footer .btn{flex:1 1 0;min-width:0}

.preview-bar{display:flex;align-items:center;justify-content:space-between;gap:12px;background:var(--redlight);padding:12px 16px;border-radius:14px;margin-bottom:14px;font-size:14px}
.preview-bar button{background:none;color:var(--red);font-weight:600}
.preview-entry{width:100%;display:flex;align-items:center;justify-content:space-between;gap:12px;padding:12px 16px;margin-bottom:16px;background:var(--redlight);color:var(--red);font-size:14px;font-weight:600;border-radius:12px;text-align:left}
.preview-entry span:last-child{font-size:22px;line-height:1}
.radius-block{padding:16px;background:#fff5f5;border-radius:16px}
.radius-label,.radius-ends{display:flex;align-items:center;justify-content:space-between;gap:8px;flex-wrap:wrap}
.radius-label{font-size:15px;font-weight:600}
.radius-label output{color:var(--red);font-variant-numeric:tabular-nums}
.radius-block p,.radius-ends{color:var(--muted);font-size:13px}
.radius-block p{margin:4px 0 0}
.age-block{margin-top:12px}
.filter-track{position:relative;height:44px;touch-action:pan-y;cursor:pointer;user-select:none;--from:0%;--to:100%}
.filter-track:before{content:"";position:absolute;inset:19px 10px;height:6px;border-radius:8px;background:linear-gradient(to right,#dedde1 var(--from),var(--red) var(--from),var(--red) var(--to),#dedde1 var(--to))}
#location-form .filter-track input{position:absolute;inset:0;height:44px;margin:0;padding:0;border:0;background:transparent;appearance:none;-webkit-appearance:none;cursor:pointer;touch-action:pan-y}
.filter-track input::-webkit-slider-thumb{-webkit-appearance:none;appearance:none;-webkit-box-shadow:none;box-shadow:none;border:0;filter:none;width:20px;height:20px;border-radius:50%;background:var(--red)}
.filter-track input::-moz-range-thumb{box-shadow:none;filter:none;width:20px;height:20px;border:0;border-radius:50%;background:var(--red)}
#location-form .filter-track input,#location-form .filters-footer .btn{box-shadow:none}
.filter-track input:focus-visible{z-index:1}
.filter-track input:focus-visible::-webkit-slider-thumb{outline:2px solid var(--red);outline-offset:3px}
.filter-track input:focus-visible::-moz-range-thumb{outline:2px solid var(--red);outline-offset:3px}
#location-form .age-track input{pointer-events:none}
.filter-track input::-moz-range-track{background:transparent;border:0}
.filter-track input::-moz-range-progress{background:transparent}
.filter-track input::-webkit-slider-runnable-track{background:transparent;border:0}
body :is(input:not([type=checkbox],[type=radio],[type=range],[type=file]),select,textarea):focus{border-color:var(--red);outline:none;box-shadow:none}
/* The decision bar is a sibling of the profile, fixed to the viewport. */
.app.discover-page.has-candidate{
 --nav-offset:var(--nav-height);--bar-width:520px;
 padding-bottom:calc(var(--nav-offset) + var(--decision-height) + 2 * var(--bar-inset) + var(--space-4) + env(safe-area-inset-bottom))
}
@media(max-width:760px){
 /* Fit the 4:5 card above both fixed bars, including on narrow tablet windows. */
 .app.discover-page.has-candidate{
  --heading-space:0px;
  --reserved:calc(var(--header-height) + var(--page-gap) + var(--heading-space) + var(--nav-offset) + var(--decision-height) + 2 * var(--bar-inset) + 28px + env(safe-area-inset-bottom));
  --bar-width:clamp(260px,calc((100dvh - var(--reserved)) * .8),488px)
 }
 .app.discover-page.has-candidate:has(>.likes-heading){--heading-space:52px}
 .app.discover-page.has-candidate .discover-layout{max-width:var(--bar-width);margin-inline:auto}
}
.app.discover-page.has-candidate .swipe-actions{
 position:fixed;inset:auto 0 calc(var(--nav-offset) + env(safe-area-inset-bottom));z-index:15;
 width:100%;max-width:calc(var(--bar-width) + 2 * var(--gutter));margin:0 auto;
 padding:var(--bar-inset) var(--gutter);
 gap:var(--space-3);background:white;border:0;box-sizing:border-box
}
.discover-page .profile-card{display:block}
@media(min-width:521px) and (max-width:760px){
 .top{padding-inline:calc((100% - 488px)/2)}
 .discover-page .profile-visual,.discover-page .gallery-nav{width:100%}
}
.discover-page .profile-body{padding-top:var(--space-4)}
.swipe-actions .btn{display:flex;align-items:center;justify-content:center;line-height:1}
.swipe-actions .btn svg{display:block;width:20px;height:20px;flex:none}
@media(min-width:761px){
 .app.discover-page,.app.inbox,.app.settings{max-width:calc(520px + 2 * var(--gutter))}
 .discover-page .profile-photo{width:100%;height:auto;aspect-ratio:4/4.25}

}
.dialog-bg:has(.plus-top){z-index:100;display:grid;place-items:center;padding:var(--gutter)}
.dialog-bg .dialog:has(.plus-top){width:min(100%,440px);max-width:100%;height:auto;max-height:min(86dvh,calc(100dvh - 2 * var(--gutter) - env(safe-area-inset-top) - env(safe-area-inset-bottom)));border-radius:24px;padding:0;background:white;box-shadow:0 18px 64px #16071230;overflow:auto}
.plus-top{position:sticky;top:0;z-index:1;background:white;display:flex;align-items:center;justify-content:space-between;padding:14px 24px 8px 24px}
.plus-top strong{font-size:21px;color:var(--red)}
.dialog .close-icon{background:transparent;border:0;box-shadow:none}
.plus-content{padding:0 24px 24px}
.plus-content .pass-card{background:transparent;padding:0;border:none;margin:0}
.plus-content .pass-card h2{font-size:clamp(30px,5vw,44px);margin:14px 0}
.plus-content .pass-card p{font-size:16px}
.plus-content .pass-card .pass-label{font-size:22px}
.plus-content .pass-card .btn{min-height:54px}
.purchase-tag{display:inline-block;background:#ffffff30;border-radius:20px;padding:4px 9px;margin-left:6px;font-size:12px;vertical-align:middle}
.plus-content .plus-benefits li,.plus-content .plus-price{border-color:var(--line)}
.discover-page #swipe-card{overflow-anchor:none}
/* Discover portrait and photo navigation */
.app .app-heading h1{margin:0}
.discover-page .location-filter{min-height:34px;padding:6px 12px;gap:6px;font-size:13px;position:relative}
.location-filter:after{content:'';position:absolute;inset:-5px 0}
.discover-page .location-filter svg{width:16px;height:16px}
.discover-page .profile-visual{position:relative;border-radius:22px;overflow:hidden;isolation:isolate;background:#ddd}
.discover-page .profile-visual .profile-photo,.discover-page .vacant .profile-visual,.setup .photos .photo-slot{width:100%;height:auto;min-height:0;max-height:none;aspect-ratio:4/5}
.discover-page .profile-photo{border-radius:0}
.profile-card .profile-photo img,.setup .photos .photo-slot img{object-fit:cover;object-position:50% 35%}
.discover-page .profile-visual .gallery-nav{position:absolute;inset:0;z-index:3;margin:0;padding:0;pointer-events:none;min-height:0}
.profile-visual .gallery-nav .photo-dots{position:absolute;inset:auto 0 0;gap:6px;padding:0 16px;background:linear-gradient(transparent,#0005);pointer-events:auto}
.profile-visual .gallery-nav .photo-dots button,.profile-visual .gallery-nav .photo-dots button.on{width:auto;flex:1;height:36px}
.profile-visual .gallery-nav .photo-dots button:after{inset:auto 0 14px;height:3px;background:#ffffff70}
.profile-visual .gallery-nav .photo-dots button.on:after{background:white}



.profile-details{display:flex;align-items:center;justify-content:space-between;gap:12px;margin-bottom:16px}
.profile-caption{min-width:0;text-align:left}
.profile-card{--profile-text:16px}
.profile-card .identity-line h2{margin:0;overflow-wrap:anywhere;color:var(--ink)}
.profile-card .profile-caption .location{display:flex;align-items:flex-start;flex-wrap:nowrap;gap:6px;margin-top:4px;font-size:var(--profile-text);font-weight:400;line-height:1.5;color:var(--muted);overflow-wrap:anywhere}
.profile-card .profile-caption .location .icon svg{width:20px;height:20px;margin-top:2px;flex:none}
.portrait-tools:empty{display:none}
.portrait-tools .profile-options{position:static;color:var(--ink)}
.portrait-tools{margin-inline-start:auto;flex:none}
/* The last dot ends at 20.9 in a 24-unit viewBox. Align its ink, not the touch target. */
body .app .portrait-tools .profile-options{justify-items:end}
.portrait-tools .profile-options svg{fill:currentColor;transform:translateX(3px)}
.discover-page .profile-body.taste-list{
 display:grid;grid-template-columns:repeat(2,minmax(0,1fr));
 min-width:0;gap:12px;margin:16px 0 0;padding:0;background:transparent
}
.profile-card .taste-list .taste-row{
 display:grid;grid-template-columns:auto minmax(0,1fr);align-content:start;align-items:center;
 gap:10px 8px;min-width:0;padding:clamp(12px,3vw,16px);border:1px solid var(--line);border-radius:16px;background:white
}
.taste-row p,.taste-row.wide,.taste-row:last-child:nth-child(odd),
.taste-row:nth-child(odd):has(+ .wide),.taste-row.wide:nth-child(odd) + .taste-row{grid-column:1/-1}
.taste-row svg,.row-arrow{width:22px;height:22px;flex:none;stroke:currentColor;stroke-width:1.8;stroke-linecap:round;stroke-linejoin:round;fill:none}
.profile-card .taste-list .taste-row svg{color:var(--muted);padding:0}
@media(max-width:340px){.discover-page .profile-body.taste-list{grid-template-columns:minmax(0,1fr)}}
.profile-card .taste-list .taste-row :is(h3,p){margin:0;min-width:0;overflow-wrap:anywhere;font-size:var(--profile-text);line-height:1.5;text-align:left}
.taste-row h3{font-weight:400;color:var(--muted)}
.taste-row p{color:var(--ink);font-weight:600;white-space:pre-line}
.discover-page .swipe-actions .btn{border-radius:15px;min-height:50px;font-size:16px}
.discover-page .swipe-actions .btn:not(.secondary){box-shadow:0 4px 12px #ed244822}
.row-arrow{color:var(--muted);width:24px;height:24px}
.app>.status-panel,.discover-layout .status-panel{max-width:520px}
.loading-profile{aspect-ratio:4/5;border-radius:22px;background:linear-gradient(115deg,#f7f6f5,#eeeef0,#f7f6f5)}
.preview-entry,.preview-bar{margin:0 auto 12px;padding:8px 12px;font-size:13px;line-height:1.4}
.preview-bar button{flex-shrink:0;min-height:36px}
.plan-summary{font-size:17px;font-weight:600;line-height:1.4;margin:20px 0 10px}
.live-pass{border-top:1px solid var(--line);margin-top:22px;padding-top:18px}
.own-preview .profile-photo{cursor:pointer}
.own-preview .preview-controls{position:sticky;bottom:0;z-index:16;background:white;border-top:0;display:flex;gap:12px;padding:12px 0 calc(12px + env(safe-area-inset-bottom))}
.own-preview .preview-controls button{flex:1;min-height:50px;border-radius:14px;padding-inline:8px}
.app.own-preview{padding-bottom:0}
.own-preview .app-heading .btn{padding:6px 10px;min-height:38px}
.pass-card h2{text-wrap:balance}
.pass-card .plus-pitch{font-size:16px;line-height:1.45;max-width:39ch;margin:0 0 20px}
.plus-content .pass-card h2{font-size:clamp(21px,5vw,25px);line-height:1.16;margin:4px 0 18px}
body .plus-content .plan-options{margin:0 0 16px}
body .plus-content .pass-card .btn.full{margin:0}
@media(max-height:480px) and (min-width:400px){
 body .plus-content .pass-card h2{font-size:17px;margin:0 0 12px}
 body .plus-content .pass-card h2 br{display:none}
 body .plus-content .pass-card .plan-options{grid-template-columns:repeat(3,minmax(0,1fr));gap:6px;margin-bottom:12px}
 body .plus-content .plan-options button[data-action=plan-term]{display:grid;justify-items:center;padding:8px 2px;gap:3px;font-size:14px}
 body .plus-content .plan-options button strong{margin:0}
}
.pass-card .plus-benefits{margin:16px 0 20px;padding:0;border-block:1px solid var(--line)}
.pass-card .plus-benefits li{padding:12px 0}
.pass-card .plus-benefits span{margin-top:2px;line-height:1.4}
.pass-card .plan-summary{font-size:15px;margin-top:0}
.pass-card .plan-options button{margin-top:0}
.pass-card .preview-amount{white-space:nowrap;font-variant-numeric:tabular-nums}
.pass-card .btn[data-action=preview-purchase]{padding-inline:8px;}
@media(max-height:740px){.plus-content{padding-bottom:18px}.plus-content .plus-benefits li{padding:9px 0}.plus-content .plus-pitch{margin-bottom:12px}}
.meetup-toolbar.preview-warning{display:block;text-align:center;font-size:12px;color:var(--muted);padding:9px}

.header-actions .location-filter{position:relative;min-height:36px;padding:6px 12px;font-size:13px}

.conversation-list .match-row{padding:16px 0;gap:14px;border-radius:0}
.conversation-list .meta{min-width:0;flex:1}
.conversation-list .avatar{display:grid;width:56px;height:56px;margin:0}
.snippet,.thread-name>*{display:block;white-space:nowrap;text-overflow:ellipsis;overflow:hidden}
.snippet{margin-top:5px;font-size:14px;color:var(--muted)}
.conversation{position:fixed;inset:0;height:100dvh;background:white;display:grid;grid-template-rows:auto minmax(0,1fr) auto auto;grid-template-columns:minmax(0,1fr);--edge:max(16px,calc((100% - 520px)/2))}
.conversation-head,.thread-person,.thread-planner,.match-profile-top{display:flex;align-items:center;gap:10px}
.conversation-head{padding:calc(10px + env(safe-area-inset-top)) calc(var(--edge) - 10px) 10px;border-bottom:1px solid var(--line)}
.thread-person,.thread-menu,.thread-back{background:none;color:var(--ink);padding:0}
.thread-person{flex:1;min-width:0;text-align:left}
.thread-name{min-width:0}
.thread-name small{margin-top:3px;color:var(--muted);font-size:13px}
.thread-person .avatar{display:grid;width:44px;height:44px;margin:0}
.thread-back,.thread-menu{width:44px;height:44px;flex:none;display:grid;place-items:center}
.thread-back svg{transform:rotate(180deg);color:inherit}
.thread-menu svg{width:24px;fill:currentColor}
.thread-planner{padding:10px var(--edge);justify-content:space-between;border-bottom:1px solid var(--line)}
.thread-planner .presence{margin:0;text-align:right;font-size:12px}
.thread-planner button{display:flex;align-items:center;gap:7px;font-weight:600;font-size:14px;color:var(--red);background:var(--redlight);padding:10px 15px;border-radius:22px;white-space:nowrap}
.thread-planner svg,.conversation .chat-form .btn svg{width:19px;height:19px;fill:none;stroke:currentColor;stroke-linecap:round;stroke-linejoin:round;stroke-width:1.9}
.conversation .chat-body{padding:18px var(--edge);overscroll-behavior:none}
.conversation .chat-body>*{flex-shrink:0}
.conversation .bubble{font-size:15px;max-width:min(82%,480px)}
.conversation .bubble:not(.mine){background:#f3f3f5}
.conversation .chat-form{padding:12px var(--edge) calc(12px + env(safe-area-inset-bottom));align-items:center;gap:10px;background:white}
.conversation .chat-form input{min-width:0;flex:1;margin:0;border-radius:24px;padding:0 16px;height:46px;font-size:16px}
.conversation .chat-form .btn{display:grid;place-items:center;flex:none;min-width:0;min-height:0;width:46px;height:46px;border-radius:50%;padding:0}
.conversation .chat-form .btn svg{width:24px;height:24px;stroke-width:2.4}
.dialog-bg:has(.match-profile){padding:0}
.dialog-bg .dialog:has(.match-profile){width:100%;height:100dvh;max-width:none;max-height:none;border-radius:0;margin:0;padding:0}
.app.match-profile{max-width:560px;margin:auto;padding:0 16px}
.match-profile-top{position:sticky;top:0;z-index:10;background:white;padding:calc(6px + env(safe-area-inset-top)) 0 6px;margin-left:-10px}
.meetup-form .field,.meetup-form input{min-width:0;max-width:100%}
@media(max-width:390px){.meetup-form .grid2{grid-template-columns:1fr}}
.meetup-form .bill-choice{margin:16px 0}
.plan-picks{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px}
body .plan-picks button,.custom-plan{display:grid;place-items:center;position:relative;background:white;color:var(--ink);border:1px solid var(--line);border-radius:var(--control-radius);font-size:clamp(13px,3.8vw,15px);font-weight:600;padding:0 2px;min-width:0;height:var(--action-height);text-align:center}
body .plan-picks button[aria-pressed=true],.custom-plan.chosen{color:var(--red);background:var(--redlight);border-color:var(--red)}
body .plan-picks button:disabled{opacity:.35;cursor:default}
.custom-plan:focus-within{outline:2px solid var(--red)}
body .meetup-form .field .custom-plan input{position:absolute;inset:0;opacity:0;width:100%;height:100%;min-width:0;margin:0;padding:0;cursor:pointer}
.custom-plan input::-webkit-calendar-picker-indicator{position:absolute;inset:0;width:100%;height:100%;margin:0;padding:0;cursor:pointer}
.meetup-form .bill-choice>div{grid-template-columns:repeat(2,minmax(0,1fr));gap:var(--space-3)}
.meetup-form .bill-choice input{width:100%}
.thread-planner .date-summary{display:block;min-width:0;background:none;color:var(--ink);text-align:right;padding:3px 0;border-radius:0}
.thread-planner .date-summary[hidden],.thread-planner:has(.date-summary:not([hidden])) .presence{display:none}
.date-summary strong,.date-summary small{display:block;overflow:hidden;text-overflow:ellipsis}
.date-summary small{color:var(--muted);margin-top:4px;font-size:13px;font-weight:400}
@media(max-width:480px){.thread-planner:has(.date-summary:not([hidden])){flex-wrap:wrap;gap:6px}.thread-planner .date-summary{width:100%;text-align:left}}
.discover-layout .status-panel:has(.secret-likes){min-height:0;padding:20px 8px;border:0}
.discover-layout .secret-likes{margin-bottom:0}
.discover-layout .pass-card{margin:16px 0 0;background:white;border:1px solid var(--line);padding:clamp(16px,4vw,24px)}
.settings-wheel{display:grid;place-items:center;width:44px;height:44px;background:transparent;color:var(--ink);padding:0;border:0}
body .top .header-actions .settings-wheel .icon svg{width:24px;height:24px;stroke-width:1.85;stroke-linecap:round;stroke-linejoin:round;fill:none}
.app.profile-tab{padding-bottom:var(--space-10)}
.settings .app-heading .btn{min-height:38px;padding:6px 14px;font-size:14px}
@media(max-width:760px){.app.profile-tab{padding-bottom:calc(var(--nav-height) + var(--space-6) + env(safe-area-inset-bottom))}}
.header-actions .location-filter{display:grid;place-items:center;width:44px;height:44px;min-height:44px;border:none;background:transparent;padding:0;color:var(--ink)}
.header-actions .location-filter .icon svg{width:25px;height:25px}
.header-actions .location-filter[data-active=true]{color:var(--red)}
.app .likes-heading{justify-content:flex-start;gap:10px}
.likes-count{display:inline-grid;place-items:center;border-radius:20px;background:var(--redlight);color:var(--red);min-width:30px;padding:4px 10px;font-size:15px;font-weight:700;font-variant-numeric:tabular-nums}
.like-list{list-style:none;margin:0;padding:0}
.like-row,.chat-link,.avatar-link{background:none;color:var(--ink);min-width:0;border:none;padding:0;text-align:left;display:flex;align-items:center;gap:14px}
.like-row{width:100%;padding:14px 0;border-bottom:1px solid var(--line)}
.like-row small{display:block;color:var(--muted);margin-top:4px}
.like-row svg,.chat-link .row-arrow{margin-left:auto;flex:none;color:var(--muted)}
.like-row .avatar,.blur-face{flex:none;display:grid;border-radius:50%;width:56px;height:56px;margin:0}
 .liked-person .blur-face{position:absolute;inset:0;width:100%;height:100%;border-radius:0;overflow:hidden}
.liked-person .blur-face:before{content:"";position:absolute;inset:0;background:url(https://fooddate.app/samples/swiss-0.jpg) var(--col) var(--row)/300% 400%;filter:blur(15px);transform:scale(1.18)}
.liked-person .blur-lines{display:grid;gap:10px;filter:blur(5px);padding-block:5px}
.liked-person .blur-lines:before,.liked-person .blur-lines:after{content:"";border-radius:8px;height:14px;background:#fff;width:var(--name)}
.liked-person .blur-lines:after{height:10px;width:46%;opacity:.82}
.liked-person .liked-lock{position:absolute;top:50%;left:50%;transform:translate(-50%,-50%);display:grid;place-items:center;width:42px;height:42px;background:#10131b59;border:1px solid #ffffff55;border-radius:50%;color:white;z-index:1}
.liked-lock svg{width:22px;height:22px}
.liked-grid+.btn{margin-top:var(--panel-gap)}
.locked svg{width:19px;height:19px;fill:none;stroke:currentColor;stroke-width:1.7}
.conversation-list .match-row{display:flex;align-items:stretch;padding:0}
.avatar-link{flex:none;padding:14px 0}
.chat-link{flex:1;padding:14px 0}
.chat-link strong,.like-row strong{font-size:17px;}
.chat-link .meta{display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.chat-link .snippet{display:block}
.dialog-bg .dialog:has(.match-profile){scroll-padding-top:70px}
.app.match-profile{max-width:none;padding:0}
.match-profile>:is(.profile-card,.preview-controls){width:calc(100% - 32px);max-width:520px;margin-inline:auto}
.match-profile-top{margin:0;padding:calc(10px + env(safe-area-inset-top)) calc(max(16px,(100vw - 760px)/2) - 10px) 10px;border-bottom:1px solid var(--line);margin-bottom:14px}
/* Keep the message pane as the sole native touch scroll surface. */
.conversation .chat-body{
 min-height:0;overflow-y:auto;overflow-x:hidden;overflow-anchor:none;
 scroll-behavior:auto;overscroll-behavior-y:contain;touch-action:pan-y pinch-zoom;
 -webkit-overflow-scrolling:touch
}
body:has(.conversation){overflow:hidden;overscroll-behavior:none}
.plan-info strong{font-size:17px;}
.plan-info small{color:var(--muted);font-size:13px}
.conversation-list .match-row{gap:0}
.conversation-list .avatar-link{padding-right:14px}
/* Shared page rhythm, controls and responsive gutters */

.app:is(.inbox,.settings,.discover-page):not(.match-profile){padding-top:var(--page-gap)}
.app .app-heading,.app .profile-card .identity-line{
 display:flex;align-items:center;min-height:var(--action-height);padding-block:0
}
.app .profile-card .profile-details{align-items:flex-start}
.app .profile-card .profile-caption .location{margin-top:0}

.app .app-heading h1,.single-setup .setup-header h1,.profile-card .identity-line h2{font-weight:700;font-size:var(--type-heading);line-height:1.16;}
.app .app-heading .btn{min-height:var(--action-height);padding:0 12px}
.app .profile-details .profile-caption{padding:0}
.discover-page .profile-visual{border-radius:20px}
.discover-page .swipe-actions .btn,.dialog .btn,.auth-box .btn,.status-panel .btn,.setup-footer .btn{border-radius:var(--control-radius);font-weight:600}
.auth-box .field,.single-setup .field,.meetup-form .field{margin-bottom:18px;gap:8px}
.auth-box .field label,.single-setup .field label,.meetup-form .field label{font-size:14px;font-weight:600}
.auth-box .field input,.single-setup .field :is(input,textarea,select),.meetup-form .field input,.input{border-radius:var(--control-radius)}
.auth-box,.single-setup{line-height:1.45}
.single-setup .setup-section{padding-bottom:24px;margin-bottom:24px}
.single-setup .setup-section h2,.settings-group h2{}
.settings .settings-group{margin-bottom:28px}
.settings .settings-group h2{font-size:14px;font-weight:600;line-height:1.4;color:var(--muted);margin:0 0 6px;text-transform:none}
.settings-group .setting-row{min-height:54px;padding:14px 0;font-size:16px}
.settings .plan-info>div{border:0;padding:14px 16px;background:var(--surface);border-radius:14px}
.settings .plan-info small{font-size:13px}
.dialog-bg .dialog:not(:has(.match-profile,.plus-top)){border-radius:22px;padding:clamp(18px,4vw,26px)}
.dialog h2,.status-panel h2{line-height:1.2;}
.dialog:not(:has(.match-profile)) p,.status-panel p{line-height:1.5}
.plus-content .plus-benefits li{padding:14px 0}
.plus-content .pass-card .plan-summary{line-height:1.45;font-size:14px;color:var(--muted);font-weight:400;margin:12px 0}
.plus-content .pass-card .btn{min-height:48px}

.like-list .like-row{padding:16px 0;gap:14px}
.conversation-list .avatar-link,.conversation-list .chat-link{padding-block:16px}
.conversation-list .match-row:last-child,.like-list li:last-child .like-row{border-bottom:0}
.conversation .bubble{padding:11px 15px;line-height:1.45}
.conversation .chat-body{gap:10px}
@media(max-width:420px){
 .plus-content{padding:0 18px 20px}.plus-top{padding:12px 18px 8px 18px}
 .app .app-heading{margin-bottom:16px}.profile-details{margin-bottom:14px}


 .conversation-list .chat-link,.conversation-list .avatar-link,.like-list .like-row{padding-block:14px}
}
/* Shared controls and content spacing */
:root{--ui-icon:26px;--ui-hit:48px;--panel-inset:20px;}
@media(max-width:760px){.app:is(.discover-page,.inbox){--page-gap:var(--gutter)}}
/* Align the visible capitals with the photo edge, independent of badge and back button height. */
.app:is(.discover-page,.inbox) > .app-heading{
 --title-size:var(--type-heading);
 min-height:0;height:calc(var(--title-size) * .73)
}
.app:is(.discover-page,.inbox) > .app-heading h1{font-size:var(--title-size)}
@media(max-width:360px){:root{--panel-inset:16px}}
body .app .app-heading,.single-setup .setup-header{margin-bottom:var(--panel-gap)}
.app .profile-details,.app .preview-bar,.app .preview-entry,.app .match-profile-top{margin-bottom:var(--panel-gap)}
.app .profile-details,.conversation-head,.match-profile-top,.thread-person,.thread-planner,.own-preview .preview-controls,.app .swipe-actions,.dialog .filters-footer{gap:var(--space-3)}
.app .like-row,.app .setting-row,.app .conversation-list .avatar-link,.app .conversation-list .chat-link{padding-block:var(--space-4)}
.app .like-row,.app .chat-link,.app .setting-row{gap:var(--space-3)}
.app .conversation-list .avatar-link{padding-right:var(--space-3)}
.app .settings-group,.single-setup .setup-section{margin-bottom:var(--space-6)}
.app .settings-group h2,.single-setup .field-label{margin-bottom:var(--space-2)}
body .auth-box .field,body .single-setup .field,body .meetup-form .field{margin-bottom:var(--space-4);gap:var(--space-2)}
body .single-setup .field:last-child{margin-bottom:0}
body .field :is(input:not([type=radio],[type=checkbox]),textarea,select),body .input,body .choice button,body .filter-group span,body .plan-options button{border-radius:var(--control-radius)}

body .choice button.selected,body .filter-group input:checked+span,body .plan-options button[aria-pressed=true]{border-color:var(--red);background:var(--redlight);color:var(--red);box-shadow:none}
/* One action size across pages, forms, cards and overlays. */
body :is(.app,.dialog,.auth-box,.single-setup,.status-panel,.meetup-card,.conversation) button.btn:not(.close-icon),
body #location-form .filters-footer .btn,
body .setup-section .choice button,body .filter-group label span,body .pass-card .plan-options button,
body .app .preview-entry,body .preview-bar button,body .app .setting-row,body .dialog .setting-row,
body .conversation .starter button,body .thread-planner button:not(.date-summary),body .city-retry,
body .password-wrap button,body .photo-slot button.replace-photo{
 box-sizing:border-box;min-height:var(--action-height);height:var(--action-height);padding:0 12px;
 border-radius:var(--control-radius);font-size:var(--action-font);font-weight:600;
 line-height:1.25;box-shadow:none;white-space:normal
}
body button.btn,body .conversation .starter button{display:inline-flex;align-items:center;justify-content:center;gap:var(--space-2);text-align:center}
body .app .setting-row,body .dialog .setting-row{padding-inline:0;border-radius:0;font-weight:500}
body .setup-section .choice{display:grid;grid-template-columns:repeat(2,minmax(0,1fr))}
body .setup-section .choice button{width:100%;min-width:0;padding:12px 16px;line-height:1.4;height:auto;min-height:var(--action-height);overflow-wrap:anywhere}
body .setup-section .choice button:only-child,body .setup-section .choice button:last-child:nth-child(odd){grid-column:1/-1}
body .filter-group label span{padding:0 6px}
body .filter-group label{min-height:var(--action-height)}
.pass-card .plan-options{display:grid;gap:6px}
body .pass-card .plan-options button{
 display:flex;align-items:center;gap:10px;width:100%;padding-inline:14px;
 background:var(--surface);color:var(--ink);border:1px solid transparent;text-align:left
}
body .pass-card .plan-options button[aria-pressed=true]{background:var(--redlight);border-color:var(--red);color:var(--red)}
.pass-card .plan-options strong{margin-left:auto;font-size:inherit;white-space:nowrap;font-weight:700;font-variant-numeric:tabular-nums}
.pass-card .plan-options small{font-size:12px;font-weight:500}
@media(max-width:360px){body .pass-card .plan-options button{gap:7px;padding-inline:9px}}
body .app .swipe-actions,body .own-preview .preview-controls{display:grid;grid-template-columns:repeat(2,minmax(0,1fr))}
body .own-preview .preview-controls button:only-child{grid-column:1/-1}
body .conversation .starter button{width:100%;height:auto;padding-block:4px}
body .setup .photos{align-items:start}
body .setup .photos .photo-slot:has(img){aspect-ratio:auto;background:transparent;overflow:visible;border:0;cursor:default}
body .setup .photos .photo-slot img{display:block;aspect-ratio:4/5;height:auto;border-radius:var(--control-radius)}
body .photo-slot .replace-photo{
 position:static;transform:none;display:grid;place-items:center;width:100%;height:var(--action-height);
 padding:0 2px;background:white;border:1px solid var(--line);border-radius:var(--control-radius);color:var(--ink);box-shadow:none
}
body .setup .photos .photo-slot button{padding-inline:2px}
body .photo-slot .replace-photo{order:2}
body .profile-visual .gallery-nav .photo-dots button,body .profile-visual .gallery-nav .photo-dots button.on{height:var(--ui-hit)}
body .top .nav button{min-height:var(--ui-hit)}
body .conversation .chat-form button.btn{padding:0}
body .btn.secondary:not(:disabled){background:white;color:var(--ink);border:1px solid #dcdce2}
body .btn.full+.btn.full{margin-top:var(--space-3)}
body .btn:not(:disabled):focus-visible,body button:focus-visible{outline:2px solid var(--ink);outline-offset:2px}
body .conversation .chat-form :is(input,button.btn){height:var(--action-height);min-height:var(--action-height);border-radius:24px}
body .conversation .chat-form button.btn{width:var(--action-height);min-width:var(--action-height);border-radius:50%}
body .thread-planner button:not(.date-summary){gap:var(--space-2)}
body .header-actions :is(.settings-wheel,.location-filter),body .portrait-tools .profile-options,body .thread-menu,body .thread-back,body .dialog .close-icon{
 display:grid;place-items:center;width:var(--ui-hit);height:var(--ui-hit);min-height:var(--ui-hit);padding:0;flex:none;color:var(--ink);background:transparent;border:0;box-shadow:none;border-radius:0
}
body .top .nav button svg,body .top .header-actions button svg,body .app .portrait-tools .profile-options svg,body .thread-menu svg,body .row-arrow,body .dialog .close-icon svg,body .app .swipe-actions .btn svg,body .conversation .chat-form .btn svg,body .thread-planner button svg,body .like-row.locked svg,body .taste-list .taste-row svg{display:block;width:var(--ui-icon);height:var(--ui-icon);flex:none;vertical-align:middle}

body .top .header-actions .location-filter[data-active=true]{color:var(--red)}

body .app .profile-photo,body .app .profile-photo:active{cursor:pointer}
body .empty-likes{display:grid;grid-template-columns:minmax(0,1fr);gap:var(--panel-gap)}
body .status-panel{
 width:100%;max-width:520px;margin:0 auto;display:flex;flex-direction:column;align-items:stretch;gap:var(--space-2);
 padding:var(--panel-inset);border:1px solid var(--line);border-radius:var(--panel-radius);text-align:center;background:white;box-shadow:none
}
body .status-panel h2{margin:0;font-size:21px;font-weight:700;line-height:1.25;color:var(--ink)}
body .status-panel p{margin:0 auto;max-width:38ch;line-height:1.5;font-size:15px;color:var(--muted);text-wrap:pretty}
body .status-panel .btn{width:100%;margin:var(--space-2) 0 0}
body .status-panel .btn+.btn{margin-top:0}
body .settings .plan-info .plan-details{display:grid;gap:var(--space-2);padding:var(--panel-inset);border-radius:var(--panel-radius);background:var(--surface)}
.plan-details .btn{margin-top:var(--space-2)}
@media(max-width:380px){
 body #location-form .filters-footer .btn,body .app .swipe-actions button.btn:not(.ghost,.close-icon),body .meetup-card button.btn:not(.ghost,.close-icon){padding-inline:6px}
}
.profile-visual .photo-track{transform:translate3d(calc(var(--position) + var(--drag,0px)),0,0);transition:transform .145s cubic-bezier(.18,.76,.24,1)}
.profile-visual .photo-track.dragging{transition:none}
.profile-visual .photo-slide{backface-visibility:hidden;transition:none}
.photo-slide:has(img) .avatar-fallback{visibility:hidden}
.profile-visual .photo-track{will-change:transform}
.profile-visual .profile-photo{overscroll-behavior-x:none;overscroll-behavior-y:contain}
.profile-visual .profile-photo{touch-action:pan-y;overflow:hidden;user-select:none;-webkit-user-select:none}
@media(prefers-reduced-motion:reduce){.profile-visual .photo-track{transition:none}}
/* Keep the navigation and fixed actions aligned with the active tab. */
/* Inset tab bar aligned with the content column. */
.nav-content{display:grid;place-items:center;width:100%;height:100%;pointer-events:none}
body .top .nav button[aria-current] .nav-content>.icon{display:grid;place-items:center;width:100%;height:100%}
body .top .nav button[aria-current] .nav-content :is(.icon svg,svg.token-heart){width:26px;height:26px;color:inherit}
body .top .nav button[aria-current]:active .nav-content{opacity:.65}
body .top .nav button[aria-current]:focus-visible{outline-offset:-3px}
.top:has(.nav){grid-template-columns:minmax(0,1fr) auto}
.top .nav{
 position:fixed;inset:auto 0 0;z-index:20;display:grid;grid-template-columns:repeat(4,minmax(0,1fr));
 width:100%;height:var(--footer-height);box-sizing:border-box;
 gap:0;padding:0 max(8px,calc((100% - 520px)/2)) env(safe-area-inset-bottom);
 background:white;border-top:1px solid var(--line)
}
.top .nav button[aria-current]{
 width:100%;min-width:0;height:100%;display:flex;flex-direction:column;align-items:center;justify-content:center;
 gap:0;padding:0 2px;border:0;font-size:12px;line-height:1.2;font-weight:600
}
body .top .nav button[aria-current]{border:0;box-shadow:none;padding-block:0}
@media(max-width:760px){.top .nav button[aria-current]{font-size:11px}}
@media(min-width:761px){
 .top:has(.nav){padding-inline:calc((100% - 520px)/2);gap:12px}
 .top:has(.nav) .logo{font-size:26px}
 .top:has(.nav) + .app{padding-top:var(--space-5)}
 .top:has(.nav) + .app:not(.has-candidate){padding-bottom:calc(var(--nav-height) + var(--space-6) + env(safe-area-inset-bottom))}
 .toast{bottom:calc(var(--nav-height) + var(--space-4) + env(safe-area-inset-bottom))}
}

.profile-card .profile-visual{position:relative;isolation:isolate;overflow:hidden}
/* Share the space available for a 4:5 Discover portrait across desktop screens. */
@media(min-width:761px){
 :root{
  --portrait-space:calc(var(--header-height) + var(--page-gap) + var(--nav-height) + var(--decision-height) + 2 * var(--bar-inset) + 28px + env(safe-area-inset-bottom));
  --portrait-width:clamp(160px,calc((var(--signin-height,100dvh) - var(--portrait-space)) * .8),520px);
  --content-width:max(300px,var(--portrait-width));
  --desktop-inset:calc((100% - var(--content-width)) / 2)
 }
 .app.discover-page.has-candidate{--bar-width:var(--content-width)}
 .app.discover-page .profile-visual,.app.discover-page .loading-profile{max-width:var(--portrait-width);margin-inline:auto}
 .app.discover-page:has(>.likes-heading) .profile-visual{max-width:clamp(160px,calc((var(--signin-height,100dvh) - var(--portrait-space) - 22px - var(--panel-gap)) * .8),var(--content-width))}
}
.profile-visual .profile-caption{position:absolute;inset:auto 0 0;z-index:2;pointer-events:none;padding:64px 20px 18px;background:linear-gradient(transparent,rgba(0,0,0,.72))}
.profile-card .profile-visual .identity-line{min-height:0}
.profile-card .profile-visual .identity-line h2{color:white;text-shadow:0 1px 4px #0005}
.profile-visual .portrait-tools{position:absolute;inset:0 0 auto auto;z-index:4;padding:6px 8px 44px 52px;pointer-events:none;background:radial-gradient(ellipse at top right,#0008,transparent 72%)}
body .app .profile-visual .portrait-tools .profile-options{color:white;justify-items:center;pointer-events:auto}
.profile-visual .portrait-tools .profile-options svg{transform:none;filter:drop-shadow(0 1px 2px #0008)}
.conversation-head.settings-head{position:sticky;top:0;background:white;z-index:15}
.settings-head h1{margin:0;font-size:18px;font-weight:700;line-height:1.3}
.settings-head + .app.settings{padding-bottom:calc(var(--space-6) + env(safe-area-inset-bottom))}
.setup.single-setup.profile-editor{max-width:calc(520px + 2 * var(--gutter));margin:auto;padding:24px var(--gutter) calc(24px + env(safe-area-inset-bottom))}
.profile-editor .setup-section h2{font-size:19px;line-height:1.3;margin:0 0 16px}
.single-setup .setup-section:last-of-type{border-bottom:0;padding-bottom:0}
.profile-editor .setup-section .photos{margin:0;grid-template-columns:repeat(3,minmax(0,1fr))}
.setup .photos .photo-slot{position:relative;min-width:0}
body .setup .photos .photo-slot button.replace-photo{position:absolute;inset:0 0 auto auto;width:44px;height:44px;border:0;background:transparent;color:white}
.setup .replace-photo svg{box-sizing:content-box;padding:6px;background:#141418a8;border-radius:10px}
.profile-editor :is(input,textarea,select,.choice){scroll-margin-top:calc(84px + env(safe-area-inset-top))}
.profile-editor .setup-section .choice[aria-label="pay"]{grid-template-columns:1fr}

.dialog:has(.match-celebration){background:linear-gradient(180deg,var(--redlight),var(--paper) 46%);padding:clamp(20px,5vw,28px)}
.match-celebration{text-align:center}
.match-pair{display:flex;justify-content:center;position:relative;margin:0 auto 26px}
.dialog .match-pair .avatar{position:relative;width:clamp(76px,22vw,100px);height:clamp(76px,22vw,100px);margin:0;border-radius:50%;border:4px solid white;box-shadow:0 4px 14px #50132118;overflow:hidden}
.match-pair .avatar + .avatar{margin-left:-10px}
.match-pair>img{position:absolute;bottom:-10px;left:50%;transform:translateX(-50%);background:white;border-radius:50%;padding:5px;box-shadow:0 3px 10px #50132120}
.dialog .match-celebration h2{margin:0 0 8px;font-size:clamp(25px,6vw,30px);}
.dialog .match-celebration p{max-width:30ch;margin:0 auto 20px;overflow-wrap:anywhere;text-wrap:balance;font-size:16px;line-height:1.45}
.dialog:has(.match-celebration){position:relative}
.match-choices{display:grid;grid-template-columns:1fr}
.match-choices .close-icon{position:absolute;top:8px;right:8px;z-index:2}
.match-choices .btn{width:100%}
body .dialog .app.match-profile{display:flex;flex-direction:column;height:100%;padding:0;gap:0}
body .dialog .match-profile .deck-card{width:min(var(--content-width),calc(100% - 2 * var(--gutter)));flex:1;margin:0 auto calc(var(--gutter) + env(safe-area-inset-bottom))}
body .dialog .match-choices .btn{margin:0;min-width:0;padding-inline:6px;border-radius:999px}
body .dialog .match-choices .secondary{background:var(--secondary);border:0;color:#242a34}
.auth:has(>.auth-footer){display:flex;flex-direction:column;min-height:100vh;min-height:100dvh}
.auth>.auth-main{flex:1 0 auto}
.auth>.auth-footer{flex:none;width:100%;padding:12px var(--gutter) calc(20px + env(safe-area-inset-bottom))}
.auth-footer .legal-links{margin:0}

.plus-content > .inline-feedback{margin:16px 0 0;text-align:center;overflow-wrap:anywhere}
.inline-feedback{margin:12px 0 0;color:var(--muted);font-size:14px;line-height:1.4}
body .dialog-bg{position:fixed;inset:0;background:rgba(26,19,24,.32);-webkit-backdrop-filter:blur(10px);backdrop-filter:blur(10px)}
body .app.discover-page.has-candidate .swipe-actions button.btn{height:var(--decision-height);min-height:var(--decision-height);font-size:18px;border-radius:18px;gap:10px}
body .app.discover-page .swipe-actions .btn svg{width:26px;height:26px}
.profile-visual .profile-caption{display:flex;align-items:center;gap:12px;justify-content:space-between}
.profile-visual .identity-line{min-width:0}
.profile-card .taste-list .taste-row:last-child:nth-child(odd):not(.wide){grid-template-columns:auto minmax(0,1fr) minmax(0,auto)}
.profile-card .taste-list .taste-row:last-child:nth-child(odd):not(.wide) p{grid-column:3;text-align:right}
.profile-card .taste-list .taste-row{background:#fafafa;border:0;border-radius:18px;padding:16px}
.profile-card .taste-list .taste-row h3{font-size:14px;font-weight:500}
.profile-card .taste-list .taste-row p{font-size:17px;line-height:1.35}
.profile-card .taste-list .taste-row svg{color:#514e57}
body .settings .plan-info .plan-details{grid-template-rows:minmax(24px,auto) minmax(56px,auto);align-items:center}
body .settings .plan-info .plan-details strong{line-height:24px}
body .settings .plan-info .plan-details.active-plan{grid-template-rows:auto auto;align-content:center;min-height:calc(80px + var(--space-2) + 2 * var(--panel-inset))}
.active-plan strong{display:flex;align-items:center;justify-content:space-between;gap:8px;flex-wrap:wrap}
.active-plan .plan-status{font-size:13px;line-height:24px;padding:0 10px;border-radius:12px;color:var(--ink);background:#e7e7eb}
body .settings .plan-info .active-plan small{font-size:15px;line-height:1.4}
.plan-info[aria-busy=true] .plan-details strong{color:transparent;background:#e9e8ed;border-radius:8px;width:48%}
.plan-info[aria-busy=true] .plan-details:after{content:'';height:48px;background:#ebe9ee;border-radius:12px;margin-top:8px}
body .conversation-head,body .app .match-profile-top{--edge:var(--gutter);gap:0}
body .conversation-head .thread-back,body .match-profile-top .thread-back{margin-right:-6px}
body .conversation .conversation-head .thread-back{margin-right:8px}
body .thread-back .row-arrow{width:var(--ui-icon);height:var(--ui-icon)}
body .app.match-profile>.profile-card{width:calc(100% - 2 * var(--gutter));padding-bottom:calc(24px + env(safe-area-inset-bottom))}
.chat-link .meta .date-signal{display:block;width:fit-content;max-width:100%;white-space:normal;font-size:12px;line-height:1.4;font-weight:600;border-radius:20px;padding:3px 9px;margin:5px 0;background:#f1f1f5;color:#535362}
.chat-link .meta .date-signal.confirmed{background:#eaf2ff;color:#28559c}
.chat-link .meta .date-signal.incoming{background:var(--redlight);color:var(--red)}
.inbox .dates-list{gap:10px;margin:24px 0}
.inbox :is(.dates-list,.conversation-list) h2{font-size:17px;line-height:1.3;margin:0}
.inbox .date-link{background:#fff2f4;border:none;border-radius:20px;padding:14px;gap:14px;color:var(--ink)}
.inbox .date-link time{display:grid;place-content:center;border-radius:12px;background:white;width:52px;height:56px;font-size:11px;text-transform:uppercase}
.inbox .date-link time strong{font-size:22px;line-height:1.1;}
.inbox .date-link .details strong{font-size:17px}
.inbox .date-link small{font-size:14px;line-height:1.4}
.inbox .match-portrait{position:relative;display:block}
.inbox .match-portrait .avatar{width:64px;height:64px;margin:0}
.inbox .chat-link .meta strong{display:block;overflow:hidden;text-overflow:ellipsis;line-height:1.25}
.inbox .chat-link .snippet{font-size:15px;line-height:1.35;margin-top:3px}
.inbox .chat-link .meta .date-signal{margin:7px 0 0}
.inbox .chat-link .row-arrow{color:#94949e}

body .status-panel h2{}
.conversation .bubble{border-radius:18px 18px 18px 5px}
.conversation .bubble.mine{border-radius:18px 18px 5px 18px}
.table-art{display:block;width:90px;height:52px;color:var(--red);margin:0 auto}
.top .nav button[data-value=matches]{position:relative}

@media(prefers-reduced-motion:no-preference){
 /* Same compression, rebound and settle for every target. */
 .tap-pop,.top .brand-mark.pulse,.top .nav button[aria-current=page] svg,
 .match-pair>img,.decision-in{
  animation:food-pop 260ms cubic-bezier(.2,.7,.3,1)
 }
 .decision-in,.profile-tab .profile-visual.tap-pop,.tap-pop.liked-person{--pop-down:.975;--pop-up:1;transform-origin:50% 30%}
 @keyframes food-pop{
  0%{scale:var(--pop-down,.9)}
  48%{scale:var(--pop-up,1.07)}
  100%{scale:1}
 }
}
@media(max-width:1024px),(pointer:coarse){
 html body #root :is(input,select,textarea,[contenteditable=true]),html body #overlay :is(input,select,textarea,[contenteditable=true]){font-size:16px!important}
}
.tab-pending{display:grid;gap:16px}
.tab-pending i{height:76px;border-radius:16px;background:linear-gradient(#f2f2f5,#f2f2f5) 82px 20px/35% 12px no-repeat,linear-gradient(#f5f5f7,#f5f5f7) 82px 44px/53% 11px no-repeat,radial-gradient(circle at 36px 38px,#f3f3f6 27px,transparent 28px)}
body .top .header-actions{position:relative;right:calc((var(--ui-hit) - 20px)/ -2)}
body .top .header-actions button .icon{display:flex;align-items:center;justify-content:center}
@media(min-width:761px){
 body .top,body .top:has(.nav),body .top .nav{padding-inline:var(--desktop-inset)}
 body .app:not(.match-profile),body .setup.single-setup,body .setup.single-setup.profile-editor{max-width:calc(var(--content-width) + 2 * var(--gutter));margin-inline:auto;padding-inline:var(--gutter)}
 body .auth-box,body .app.match-profile>.profile-card{width:var(--content-width);max-width:100%;margin-inline:auto}
 body .conversation,body .conversation-head,body .conversation-head.settings-head,body .app .match-profile-top{--edge:var(--desktop-inset)}
 body .dialog-bg .dialog:not(:has(.match-profile)){max-width:var(--content-width)}
}
body .settings .plan-info .plan-details{background:var(--redlight);border:1px solid transparent;grid-template-rows:auto;align-content:center;min-height:142px;gap:8px}
body .settings .plan-info .plan-details strong{display:flex;align-items:center;font-size:20px;color:var(--ink)}
body .plan-info .logo{font-size:20px;color:var(--ink);gap:5px}
body .plan-info .logo .brand-mark{height:26px;width:26px}
.plan-info .plan-details:not(.active-plan) .logo{margin-right:5px}
body .plan-info .plan-details .plan-status{margin-left:auto;color:var(--red);background:white;font-size:12px}
body .plan-info .plan-details small{font-size:14px;color:var(--muted)}
body .plan-info .active-plan .logo{color:var(--red)}
body .settings .plan-info[aria-busy=true] .plan-details strong{color:transparent}
body .settings .plan-info .plan-details{min-height:calc(116px + 2 * var(--panel-inset))}
.auth-help{display:block;margin:10px auto 0;padding:12px;background:transparent;color:var(--red);font-size:15px;font-weight:600;border:0}
.auth-box .recovery-heading{font-size:24px;margin-bottom:20px}
/* Use the same header box and left alignment on tab and detail screens. */
body .top,body .conversation-head,body .app .match-profile-top{
 height:var(--header-height);min-height:var(--header-height);box-sizing:border-box;
 padding-block:var(--system-top) 0;align-items:center;border-bottom:1px solid var(--line)
}
body .conversation-head,body .app .match-profile-top{
 padding-left:max(0px,calc(var(--edge) - 18px));padding-right:max(0px,calc(var(--edge) - 10px))
}
body :is(.conversation-head,.match-profile-top) .thread-back svg{translate:min(0px,calc(var(--gutter) - 18px)) 0}
body .conversation-head.settings-head h1,body .app .match-profile-top>strong{
 display:flex;align-items:center;min-width:0;margin:0;line-height:1.2;font-size:18px;font-weight:700;
}
@media(min-width:521px) and (max-width:760px){
 body .conversation,body .conversation-head,body .conversation-head.settings-head,body .app .match-profile-top{--edge:calc((100% - 488px)/2)}
}
body button.btn:disabled{opacity:1}
body .conversation-head.settings-head h1{padding:0}
body button{-webkit-tap-highlight-color:transparent}
/* Empty screens */
.quiet-page{display:grid;gap:var(--panel-gap);width:100%;min-width:0}
body .top .nav button[aria-current] .nav-content svg{width:26px;height:26px;flex:none;stroke-width:1.9}
body .top .nav button[data-value=profile] .nav-content svg{transform:scale(1.12);stroke-width:1.7}
body .app.discover-page.has-candidate .swipe-actions button.btn[data-action=swipe]{border-radius:16px;box-shadow:none;font-weight:700;border:0}
body .app.discover-page.has-candidate .swipe-actions button.btn.secondary{background:var(--secondary);color:var(--control-ink)}
body .app.discover-page.has-candidate .swipe-actions button.btn svg{stroke-width:2.3}
body .app.discover-page.has-candidate .swipe-actions button.btn[data-value=yes] svg{fill:currentColor;stroke-width:1.2}
body .app.discover-page.has-candidate .swipe-actions button.btn:hover:not(:active){filter:none}
.liked-grid{list-style:none;padding:0;margin:0;display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:clamp(10px,3vw,16px)}
.liked-grid .liked-person{position:relative;isolation:isolate;display:flex;align-items:flex-end;width:100%;aspect-ratio:4/5;border:0;border-radius:18px;padding:0;overflow:hidden;background:#465969;color:white;text-align:left;cursor:pointer}
.liked-initial,.liked-person img,.liked-person:after{position:absolute;inset:0;width:100%;height:100%;pointer-events:none}
.liked-initial{display:grid;place-items:center;font-size:40px;font-weight:700;color:#fff9}
.liked-person img{object-fit:cover;object-position:50% 32%}
.liked-person:after{content:"";background:linear-gradient(transparent 44%,#07091038 60%,#070910dc)}
.liked-caption{z-index:1;width:100%;min-width:0;padding:clamp(10px,3.4vw,16px)}
.liked-caption strong,.liked-caption small{display:block;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:white;line-height:1.25}
.liked-caption strong{font-size:clamp(17px,4.8vw,22px);font-weight:700}
.liked-caption small{font-size:14px;margin-top:3px}
.liked-person:focus-visible{outline:3px solid var(--red);outline-offset:3px}
@media(hover:hover) and (prefers-reduced-motion:no-preference){
 .liked-person img{transition:transform .2s ease-out}
 .liked-person:hover img{transform:scale(1.04)}
}
.quiet-hero{border-radius:20px;padding:var(--panel-inset);text-align:center;min-width:0}
.quiet-hero{background:white;border:1px solid var(--line);position:relative;overflow:hidden}
.quiet-hero h2{font-size:clamp(22px,5vw,26px);line-height:1.16;margin:0;text-wrap:balance}
.quiet-hero p{font-size:15px;line-height:1.45;color:#535965;text-wrap:pretty;margin:10px auto 18px;max-width:34ch}
body .quiet-hero .btn.full+.btn.full{margin-top:10px}
body .conversation .chat-body .starter{width:100%;margin:auto;padding:14px 0}


body .conversation .thread-person .avatar{width:48px;height:48px;flex:none}
body .conversation .thread-person{gap:12px;min-height:52px;border:0;overflow:hidden}
body .conversation .thread-name{flex:1;min-width:0}
body .conversation .conversation-head .thread-back{margin-right:8px}
body .conversation .thread-name strong{font-size:18px;line-height:1.2}
body .conversation .starter strong{font-size:23px;margin:14px 0 6px}
.starter .intro-pair{display:flex;align-items:center;justify-content:center}
.starter .intro-pair .avatar{display:grid;margin:0;width:84px;height:84px;border:3px solid white}
.starter .intro-pair .avatar+.avatar{margin-left:-16px}
.starter .prompts{display:flex;flex-direction:column;align-items:center;gap:10px;margin-top:22px}
body .conversation .starter button{background:white;border:1px solid var(--line);width:fit-content;border-radius:24px;padding:11px 17px;font-weight:500;font-size:15px;line-height:1.35;color:var(--ink);margin:0}
body .conversation .starter button:focus-visible,body .conversation .starter button:active{border-color:var(--red);color:var(--red)}

@media(max-width:760px){body .top:has(.nav){padding-right:var(--gutter)}}
@media(min-width:521px) and (max-width:760px){body .top:has(.nav){padding-right:calc((100% - 488px)/2)}}
body .app.discover-page.has-candidate .swipe-actions{display:flex;align-items:center;justify-content:start;gap:10px}
body .app.discover-page.has-candidate .swipe-actions button.btn[data-action=swipe]{border-radius:var(--control-radius);flex:1 1 0;width:auto;min-width:0}
body .thread-planner{flex-wrap:wrap}
body .thread-planner .date-summary:not([hidden]){order:3;width:100%;text-align:left}

/* Keep the settings labels aligned when longer rows wrap. */
body .app.settings .settings-group .setting-row{height:auto;min-height:56px;padding:13px 0;gap:14px}
.settings-group .setting-row>span:first-of-type{flex:1;min-width:0;text-align:left}
.settings-group .setting-row .row-arrow{color:var(--muted);flex:none}
.app.settings .settings-group p{overflow-wrap:anywhere;line-height:1.45}
.app.settings .settings-group h2{color:var(--ink);font-size:17px;font-weight:700;margin-bottom:4px}
.inbox .chat-link .meta .date-signal{display:flex;align-items:center;gap:5px;padding:4px 10px}
.date-signal:before{content:"";width:14px;height:14px;background:currentColor;flex:none;mask:var(--signal) center/contain no-repeat;-webkit-mask:var(--signal) center/contain no-repeat}
.date-signal.sent{--signal:url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24' fill='none' stroke='black' stroke-width='2.5' stroke-linecap='round'%3E%3Cpath d='M5 19L19 5M6 5h13v13'/%3E%3C/svg%3E")}
.date-signal.incoming{--signal:url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24' fill='none' stroke='black' stroke-width='2.5' stroke-linecap='round'%3E%3Cpath d='M5 19L19 5M18 19H5V6'/%3E%3C/svg%3E")}
.date-signal.confirmed{--signal:url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24' fill='none' stroke='black' stroke-width='2.5' stroke-linecap='round'%3E%3Cpath d='M4 12l5 5L20 6'/%3E%3C/svg%3E")}
@media(hover:hover) and (pointer:fine){
 .settings-group .setting-row:hover,.inbox .chat-link:hover strong{color:var(--red)}

}
body :is(button,a,[role=button]):focus-visible{outline:2px solid var(--red);outline-offset:2px}
/* Shared type and spacing across the main flows. */
body :where(button,a,label,select,[role=button]){touch-action:manipulation}
body button:enabled:active:not(.photo-slot){filter:brightness(.94)}
body .app .likes-heading{align-items:center;gap:10px;margin-bottom:16px}
body .app .likes-heading h1{font-size:var(--type-heading);line-height:1.18;margin:0}
body .likes-heading .likes-count{font-size:14px;line-height:1;font-variant-numeric:tabular-nums}
body .inbox .dates-list{margin:18px 0 24px;gap:12px}
body .app .conversation-list h2,body .app .dates-list h2{font-size:18px;line-height:1.3;margin:0}
body .single-setup .setup-section h2{font-size:19px;line-height:1.25;margin:0 0 12px}
body .app .conversation-list .chat-link .meta strong{font-size:17px;}
body .inbox .chat-link .snippet{margin-top:4px;line-height:1.4}
body .app .liked-grid{gap:var(--space-3)}
body .app .liked-grid .liked-person{border-radius:16px;overflow:hidden}
body .app .likes-heading .likes-count{min-width:28px;height:28px;padding:0 8px}
body .app.inbox .conversation-list .chat-link .meta{min-width:0}
body .app.inbox .conversation-list .chat-link .snippet{font-size:15px;line-height:1.35;margin-top:4px}
body .app.settings .settings-group+.settings-group{margin-top:var(--space-6)}
body .app.settings .settings-group h2{margin-bottom:var(--space-2)}
body .dialog .dialog-actions{align-items:stretch}
body .dialog .dialog-actions button.btn{min-height:var(--action-height)}
body .liked-grid .liked-caption{padding:12px 14px 14px}
body .liked-grid .liked-caption strong{font-size:clamp(17px,4.6vw,20px);line-height:1.2;}
body .liked-grid .liked-caption small{line-height:1.35;margin-top:4px}

body .auth-box .field,body .single-setup .field{margin-bottom:18px}
body :is(.auth-box,.single-setup) .field>label,body .single-setup .field-label{display:block;font-size:15px;font-weight:600;line-height:1.4;margin-bottom:8px}
body .single-setup .setup-section:not(:last-of-type){padding-bottom:24px;margin-bottom:24px}
body .single-setup .setup-section>:last-child{margin-bottom:0}
body .conversation .starter .prompts{align-items:stretch;max-width:370px;margin:20px auto 0;gap:8px}
body .conversation .starter .prompts button{width:100%;height:auto;min-height:48px;padding:12px 16px;border-radius:14px;text-wrap:balance}
body .conversation .bubble{font-size:16px;line-height:1.4;padding:10px 14px;overflow-wrap:anywhere}
body .conversation .bubble time{font-size:12px;line-height:1.25;opacity:.8;font-variant-numeric:tabular-nums}
body .conversation .chat-body .bubble{max-width:min(85%,44ch)}
.thread-wait{margin:auto;text-align:center;color:var(--muted);font-size:14px}
body .dialog .pass-card .plan-options{gap:10px}
body .pass-card .plan-options button{padding-block:12px;height:auto;min-height:52px}
body .pass-card .plan-options button strong{}
@media(max-width:360px){
 body .app .liked-grid{gap:8px}
 body .liked-grid .liked-caption{padding:10px}
}
/* Keep sign-in and registration on the original landing page. */
body .auth-main:has(#auth-form){padding-block:clamp(20px,5dvh,48px)}
body .auth-box:has(#auth-form){max-width:388px}
body .auth-box:has(#auth-form) .auth-brand{margin-bottom:32px}
body .auth-box:has(#auth-form) .logo{font-size:42px;gap:10px}
body .auth-box:has(#auth-form) .brand-mark{width:74px;height:74px}
body .auth-box:has(#auth-form) .auth-brand p{font-size:16px;line-height:1.4;margin:10px auto 0;color:var(--muted)}
body #auth-form .field{display:grid;gap:8px;margin:0 0 18px}
body #auth-form .field>label{margin:0}
body #auth-form .field input{margin:0;min-width:0;width:100%}
body #auth-form .notice:empty{display:none}
body #root #auth-form button.btn[type=submit]:disabled{
 background:var(--berry-dark);color:white;opacity:1;cursor:progress;transition:none;filter:none
}
body .auth-box:has(#auth-form) .auth-help{margin-top:10px;min-height:44px}
body .single-setup .setup-header:has([data-action=exit-setup]){margin-bottom:20px}
html:has(#auth-form),body:has(#auth-form){overflow-y:auto}
body #root .auth-brand .logo.wordmark{font-size:42px;flex:none}
body #root .auth-brand :is(.wordmark,svg){animation:none!important;transition:none!important;transform:none!important}
body .app.discover-page .vacant .profile-visual{background:var(--surface);text-align:center}
.vacant-copy{position:absolute;inset:0;display:flex;flex-direction:column;align-items:center;overflow:auto;padding:20px 16px}
.vacant-copy:before,.vacant-copy:after{content:"";margin-block:auto}
.vacant-copy>*{flex:none;max-width:100%}
body .vacant-copy h2,body .quiet-hero h2{font-size:clamp(22px,5vw,26px);line-height:1.2;text-wrap:balance;margin:0}
.vacant-copy p{font-size:15px;line-height:1.45;color:var(--muted);text-wrap:balance;overflow-wrap:anywhere;margin:10px 0 20px;width:30ch}
body .app .vacant-copy .btn.secondary{background:white;border-color:var(--line);padding-inline:20px;border-radius:var(--action-radius)}
body .app .vacant-copy .btn.ghost{color:var(--red);margin-top:4px}
body .app .quiet-hero{padding:clamp(26px,6vw,36px) 20px;background:var(--surface);border:0}
body .quiet-hero p{color:var(--muted);margin:12px auto 0}
body .conversation .thread-planner [data-action=propose-meetup]{flex:1;justify-content:center}
/* Reserve photo space, then paint the decoded frame in one step. */
body :is(.avatar,.liked-person,.photo-slide):has(>img[data-await-photo]){background:#e6e7ea!important;color:transparent!important}
body :is(.liked-person,.photo-slide):has(>img[data-await-photo])::after,
body :is(.liked-person,.photo-slide):has(>img[data-await-photo]) :is(.liked-initial,.liked-caption,.avatar-fallback){visibility:hidden}
body img[data-await-photo]{opacity:0;transition:none}

body .app.discover-page .profile-card .profile-summary{width:100%;max-width:none;justify-self:stretch;align-self:stretch;justify-content:stretch;grid-template-columns:minmax(0,1fr);margin-inline:0;padding-inline:0;box-sizing:border-box}
body .conversation .thread-planner{border:0;padding-block:6px 0}
body .conversation .thread-planner button[data-action=propose-meetup]{border-radius:14px}
body #location-form .filters-footer .btn{margin:0;min-height:var(--action-height);border-radius:var(--action-radius)}
body #location-form .filters-footer .btn.secondary{color:var(--ink);background:var(--secondary);border:0}
body #location-form .radius-block{background:var(--surface);padding:16px;border-radius:16px}
body #location-form .filters-footer{grid-template-columns:minmax(0,2fr) minmax(0,3fr);gap:10px}
body #location-form .filters-footer button.btn{padding-inline:6px;white-space:nowrap}
body #location-form .radius-label{align-items:baseline;flex-wrap:wrap;gap:4px 10px}
#meetup-form .date-fields{display:grid;grid-template-columns:minmax(0,1.3fr) minmax(0,1fr);gap:10px}
#meetup-form .date-fields input{min-width:0;width:100%;height:48px;box-sizing:border-box;padding-inline:10px;font-size:16px;cursor:pointer}
#meetup-form details{margin:0 0 16px}
#meetup-form .date-fields .field{min-width:0;margin-bottom:8px}
#meetup-form .date-fields input{appearance:none;background:white;color:var(--ink);font-variant-numeric:tabular-nums}
#meetup-form summary{display:flex;align-items:center;gap:8px;list-style:none;min-height:44px}
#meetup-form summary::-webkit-details-marker{display:none}
#meetup-form summary::before{content:"+";font-size:20px;font-weight:500;line-height:1}
#meetup-form details[open] summary::before{content:"−"}
#meetup-form .bill-choice{margin:0}
#meetup-form .bill-choice label span{display:flex;align-items:center;justify-content:center;min-height:48px}
#meetup-form .btn.full{margin:0;border-radius:24px}
@media(max-width:360px){#meetup-form .date-fields{grid-template-columns:minmax(0,1fr)}}

#meetup-form summary{cursor:pointer;color:var(--red);font-size:15px;font-weight:600;padding:6px 0}
#meetup-form .meetup-form-note{margin:16px 0;font-size:14px;text-align:center;color:var(--muted);line-height:1.4;text-wrap:balance}
body .swipe-actions,body .swipe-actions *{-webkit-user-select:none;user-select:none;-webkit-touch-callout:none;touch-action:manipulation}
/* Neutral controls share the Pass icon colour. Preserve active and inverse icons. */

body .top .header-actions button:not([data-active=true]) svg,
body .conversation .thread-menu svg,body .thread-back svg.row-arrow,
body .app .chat-link svg.row-arrow,body .settings-group .setting-row svg.row-arrow,
body .app .row-arrow,body .dialog .row-arrow,body .thread-planner [data-action=propose-meetup] svg,
body .dialog button.close-icon .icon svg,
body .app.discover-page.has-candidate .swipe-actions button[data-value=no] .icon svg{color:var(--control-ink)}
body .dialog button.close-icon .icon svg,
body .app.discover-page.has-candidate .swipe-actions button[data-value=no] .icon svg{
 width:26px;height:26px;stroke:currentColor;stroke-width:2.3;stroke-linecap:round;stroke-linejoin:round;fill:none
}

/* Shared component roles. Keep navigation, photo controls and message send compact. */
body :is(.auth-box,.single-setup,.app,.dialog,.status-panel,.meetup-card) button.btn:not(.ghost,.close-icon),
body .dialog .match-choices button.btn,body .app .swipe-actions button.btn,
body .conversation .thread-planner button[data-action=propose-meetup]{
 border-radius:var(--action-radius);font-size:var(--action-font);font-weight:600;
}
body .app.discover-page.has-candidate .swipe-actions button.btn[data-action=swipe]{font-size:var(--type-section);border-radius:var(--control-radius);height:var(--decision-height)}
body .app.discover-page.has-candidate .swipe-actions button.btn.secondary[data-value=no]{background:white;border:1px solid #d8d8df}
body #root .app.discover-page .swipe-actions button.btn[data-action=swipe]{
 opacity:1;scale:1;transform:none;transition:filter 120ms ease-out;touch-action:manipulation
}
body #root .app.discover-page .swipe-actions button.btn[data-action=swipe]:enabled:is(:active,.press-held){
 filter:brightness(.84);transition:none
}
body #root .app.discover-page .swipe-actions button.btn[data-value=no]:enabled:is(:active,.press-held){filter:brightness(.9)}
body :is(.auth-box,.single-setup,.dialog,.status-panel,.settings) button.btn.secondary:not(.ghost,.close-icon){
 background:var(--secondary);color:var(--control-ink);border:1px solid transparent
}
body :is(.auth-box,.single-setup,.app,.dialog) button.btn.full:not(.close-icon){
 min-height:var(--action-height);height:auto;padding-block:12px;white-space:normal
}
body .dialog button.btn.full+button.btn.full{margin-top:var(--space-3)}
body .app.settings .settings-group h2,body .single-setup .setup-section h2,
body .app :is(.conversation-list,.dates-list) h2{
 font-size:var(--type-section);font-weight:700;line-height:1.3;color:var(--ink)
}
body .dialog>h2,body .dialog .filters-title h2,body .dialog .plus-top strong,
body .app .quiet-hero h2,body .app .vacant-copy h2,body .conversation .starter h2{
 font-size:var(--type-dialog);font-weight:700;line-height:1.2;text-wrap:balance
}
body .app :is(.vacant-copy,.quiet-hero) p,body .dialog>p,body .conversation .starter p{
 font-size:15px;line-height:1.5;color:var(--muted);text-wrap:pretty
}
body .app :is(.quiet-hero,.liked-person,.profile-visual,.meetup-card),body .settings .plan-info .plan-details{
 border-radius:var(--panel-radius)
}
body .dialog .setting-row,body .app.settings .setting-row{
 font-size:var(--type-body);font-weight:500;min-height:var(--action-height);height:auto;padding-block:var(--space-3)
}
body :is(.auth-box,.single-setup,.meetup-form,.dialog) .field>label,
body .single-setup .field-label,body .filter-group legend,body .radius-label label,body #age-title{
 font-size:var(--action-font);font-weight:600;line-height:1.4;color:var(--ink)
}
body .field :is(input:not([type=radio],[type=checkbox],[type=file],[type=range]),textarea,select),body .input{
 font-size:var(--type-body);border-radius:var(--control-radius)
}
body .field :is(input,textarea)::placeholder,body .input::placeholder{color:#777781;opacity:1}
body .dialog .plan-options button,body .conversation .starter .prompts button,
body .filter-group label span,body .setup-section .choice button{border-radius:var(--control-radius)}
body .app .likes-count,body .plan-info .plan-status,body .inbox .date-signal{
 border-radius:var(--action-radius);font-weight:600;line-height:1.2
}
body .conversation .chat-form input.input{border-radius:var(--action-radius);padding-inline:var(--space-4)}
/* Chevron controls stay on the white panel while pressed. */
body .dialog button:is(.setting-row,.thread-back,:has(.row-arrow)):is(:hover,:active,:focus),
body .app.settings button.setting-row:is(:hover,:active,:focus){
 background:var(--paper);filter:none;-webkit-tap-highlight-color:transparent
}

/* Equal tap targets, stationary buttons, feedback on the chosen glyph only. */
body .app.discover-page.has-candidate .swipe-actions button.btn[data-action=swipe] svg{width:30px;height:30px}
body .app.discover-page.has-candidate .swipe-actions button.btn[data-value=no] svg{stroke-width:2.6}
body .app.discover-page.has-candidate .swipe-actions button.btn[data-value=yes] svg.token-heart{width:32px;height:32px;stroke:none}
body .swipe-actions button:focus-visible{outline-offset:2px}

/* The portrait occupies the space between the fixed bars. */
body #root>.app.discover-page:is(.has-candidate,.profile-tab){
 position:fixed;inset:var(--header-height) 0 calc(var(--nav-height) + env(safe-area-inset-bottom));
 --bar-inset:clamp(12px,2dvh,16px);--page-gap:var(--bar-inset);
 min-height:0;height:auto;display:flex;flex-direction:column;padding-block:var(--page-gap) 0;
 margin-block:0;--bar-width:var(--content-width);overflow:hidden
}
body #root>.app.discover-page.has-candidate .swipe-actions{gap:var(--bar-inset)}
@media(max-width:520px) and (max-height:799px){
 body #root>.app.discover-page:is(.has-candidate,.profile-tab){--gutter:var(--bar-inset);padding-inline:var(--gutter)}
}
body #root>.app.profile-tab .swipe-actions.tour button.btn[data-action=edit]{
 background:white;color:var(--control-ink);height:var(--decision-height);padding:0;min-width:0;pointer-events:auto
}
/* Keep decisions anchored to the portrait, outside its photo tap targets. */
body #root>.app.discover-page:is(.has-candidate,.profile-tab){
 --action-space:calc(var(--decision-height) + 2 * var(--bar-inset));--decision-height:clamp(48px,7dvh,58px);
 padding-block:0;--page-gap:0
}
body #root>.app.has-candidate .discover-layout>section{position:relative}
body #root>.app.discover-page.has-candidate .swipe-actions{
 position:absolute;inset:auto 0 0;display:grid;grid-template-columns:1fr 1fr;
 justify-items:stretch;background:transparent;padding:var(--bar-inset);gap:var(--bar-inset);
 max-width:none;pointer-events:none
}
body #root>.app.has-candidate .swipe-actions button.btn[data-action=swipe]{
 display:flex;align-items:center;justify-content:center;width:100%;height:var(--decision-height);min-height:0;min-width:0;
 padding:0;border:0;border-radius:var(--control-radius);box-shadow:0 2px 8px #0002;pointer-events:auto
}
body #root>.app.has-candidate .swipe-actions button.btn[data-value=yes]{background:var(--red);color:white}
body #root>.app.has-candidate .swipe-actions button.btn[data-value=no]{background:white;color:var(--ink)}
body #root>.app:is(.has-candidate,.profile-tab) .profile-visual[data-gallery]{--caption:calc(var(--action-space) + 36px + var(--edge-gap))}
body #root>.app:is(.has-candidate,.profile-tab) .profile-visual .profile-caption{padding-bottom:var(--action-space)}
body #root>.app.has-candidate .vacant-copy{bottom:var(--action-space)}
@container (height < 390px){
 :is(.has-candidate,.profile-tab) .profile-visual .portrait-menu{bottom:var(--action-space);gap:1px}
 :is(.has-candidate,.profile-tab) .profile-visual .portrait-menu button{height:40px}
 :is(.has-candidate,.profile-tab) .profile-visual .portrait-note{bottom:calc(var(--action-space) + 40px);max-height:calc(100% - var(--action-space) - 60px)}
 :is(.has-candidate,.profile-tab) .profile-visual .profile-caption{padding-right:90px}
}
body #root>.app.discover-page .app-heading{flex:none}
body #root>.app.discover-page.has-candidate .discover-layout,
body #root>.app.discover-page.has-candidate .discover-layout>section,
body #root>.app.discover-page .profile-card,
body #root>.app.discover-page .profile-card .profile-visual,
body .app.discover-page .profile-visual .profile-photo{
 display:block;min-height:0;height:100%;max-height:none;width:100%;max-width:none;
 margin:0;padding:0;aspect-ratio:auto;box-sizing:border-box
}
body #root>.app.discover-page.has-candidate .discover-layout{flex:1;min-height:0}
body .app.discover-page.match-profile .profile-visual{height:calc(100dvh - var(--header-height) - 36px);min-height:320px}
@media(max-width:760px){
 body #root>.app.discover-page:is(.has-candidate,.profile-tab){--bar-width:488px;max-width:calc(488px + 2 * var(--gutter));margin-inline:auto}
}
body .profile-visual .photo-track{transition:none;will-change:auto}
.profile-visual[data-gallery]{--rail:64px;--edge-gap:clamp(12px,2dvh,16px);--caption:calc(36px + 2 * var(--edge-gap));container-type:size}
.profile-visual .portrait-tools{top:var(--edge-gap);right:var(--edge-gap);padding:0;background:none}
body .app .profile-visual .portrait-tools .profile-options{display:grid;place-items:center;background:transparent;color:rgb(255 255 255 / 90%);width:44px;height:44px;padding:0;box-shadow:none;border:0}
body .app .profile-visual .portrait-tools .profile-options svg{filter:drop-shadow(0 1px 2px #0009);transform:none}
.profile-card .profile-visual .profile-caption{padding:84px var(--edge-gap) var(--edge-gap);background:linear-gradient(transparent,rgba(0,0,0,.16) 35%,rgba(0,0,0,.68))}
body .app .profile-card .profile-visual .identity-line{display:block;min-width:0;width:100%}
.profile-visual .identity-line :is(h2,p){margin:0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.profile-visual .identity-line p{font-size:14px;color:white;line-height:1.4;margin-top:3px}
.profile-visual .portrait-page,.portrait-note button{position:absolute;display:grid;place-items:center;width:44px;height:44px;padding:0;border:none;background:transparent;color:white}
.profile-visual .portrait-page{top:40%;transform:translateY(-50%);z-index:2}
.portrait-page.prev{left:0}
.portrait-page.next{right:0}
body .app .portrait-page .row-arrow{color:white;filter:drop-shadow(0 1px 3px #0008)}
.portrait-page.prev svg{transform:rotate(180deg)}
.profile-visual [hidden]{display:none!important}
.portrait-menu{position:absolute;right:var(--edge-gap);bottom:var(--caption);display:grid;gap:2px;z-index:5;padding:3px;background:white;border-radius:16px;box-shadow:0 2px 12px #0002}
.portrait-menu button{display:flex;flex-direction:column;align-items:center;justify-content:center;gap:3px;width:calc(var(--rail) - 6px);height:54px;border:0;border-radius:13px;background:white;color:var(--control-ink);font-size:11px;line-height:1.2;font-weight:600;padding:0;box-shadow:none;}
.portrait-menu button[aria-expanded=true]{background:var(--red);color:white}
.portrait-menu svg,.portrait-note button svg{width:var(--ui-icon);height:var(--ui-icon);fill:none;stroke:currentColor;stroke-width:1.9;stroke-linecap:round;stroke-linejoin:round}
.portrait-note{position:absolute;left:var(--edge-gap);right:calc(var(--rail) + 2 * var(--edge-gap));bottom:var(--caption);max-height:calc(100% - var(--caption) - 60px);overflow:auto;overscroll-behavior:none;z-index:5;background:white;border-radius:16px;padding:16px;text-align:left;color:var(--ink);overflow-wrap:anywhere}
.portrait-note button{top:2px;right:2px;color:var(--control-ink)}
.portrait-note button svg{stroke-width:2.3}
.portrait-note dl{margin:0}
.portrait-note dt{font-size:13px;font-weight:500;line-height:1.35;color:var(--muted)}
.portrait-note dt:first-child{padding-right:26px}
.portrait-note dd{margin:4px 0 0;line-height:1.35;font-size:clamp(16px,4.5cqw,18px);font-weight:600;white-space:pre-line}
.portrait-note dd+dt{margin-top:16px}
@container (height < 490px){
 .portrait-page{top:25%!important}
 .portrait-menu{gap:2px}
 .portrait-menu button{height:48px;gap:3px}
}
@container (height < 310px){
 .portrait-menu{bottom:6px;right:6px;gap:1px}
 .profile-visual .portrait-tools{right:6px;top:6px}
 .portrait-menu button{height:40px}
 .profile-visual .profile-caption{padding:30px 72px 6px 12px}
 .portrait-note{bottom:6px;max-height:calc(100% - 16px)}
 .portrait-page{display:none!important}
}
body .dialog .dialog-actions{display:flex;flex-wrap:wrap;gap:var(--space-3);margin-top:var(--space-5)}
body .dialog .dialog-actions button.btn.full{width:auto;flex:2 1 144px;margin:0;min-width:0;padding-inline:10px}
body .dialog .dialog-actions button.btn.secondary{flex:1 1 88px}
body .dialog .dialog-actions button.btn.full+button.btn.full{margin:0}
body :is(.header-actions,.nav,.portrait-menu,.thread-menu,.thread-back,.dialog,.app) button:not(.btn) .icon svg,
body .top .nav button[aria-current] .nav-content svg,body .dialog button.close-icon .icon svg,
body .top .header-actions button .icon svg{width:var(--ui-icon);height:var(--ui-icon)}
body .top .nav button[data-value=profile] .nav-content svg{transform:none}
@media(pointer:coarse){
 body button:enabled:active:not(.photo-slot,.setting-row,.thread-back,.portrait-page){filter:brightness(.9)}
}
@media(pointer:coarse) and (prefers-reduced-motion:no-preference){
 body button:enabled:active:not(.photo-slot,.setting-row,.thread-back,.portrait-page){scale:.97}
}
body .top,body .conversation-head,body .match-profile-top{border-bottom:0}
/* Keep scrolling rows and fixed portraits clear of the bottom tabs. */
 :root{
 --system-top:env(safe-area-inset-top, 0px);
 --frame-gap:clamp(16px,3svh,24px);
 /* Header and footer own their spacing. Only reserve the footer once. */
 --nav-height:calc(var(--ui-icon) + 2 * var(--frame-gap));
 --header-height:calc(var(--nav-height) + var(--system-top));--footer-height:calc(var(--nav-height) + env(safe-area-inset-bottom))
}
body #root>.top:has(.nav)+.app:not(.has-candidate,.profile-tab){padding-top:0}
body #root>.conversation-head+.app.settings{padding-top:0}
body .top .nav{
 --rail:min(var(--content-width),calc(100% - 2 * var(--gutter)));
 --inset:calc((100% - var(--rail)) / 2);
 border:0;padding:0 calc(var(--inset) + 4px) env(safe-area-inset-bottom);isolation:isolate
}
@media(max-width:760px){
 body .top .nav{--rail:100%;padding-inline:0}
 body .top .nav button[aria-current]{min-width:0;min-height:48px;touch-action:none}
}
body .top .nav button[aria-current]{
 position:relative;background:transparent;box-shadow:none;color:#565762;
 touch-action:none;cursor:pointer
}
body .top .nav button[aria-current] *{pointer-events:none}
body .top .nav button[aria-current=page]{color:var(--red)}
@media(hover:hover){body .top .nav button[aria-current=false]:hover{color:var(--ink)}}
body #root>.app.discover-page:is(.has-candidate,.profile-tab){
 bottom:var(--footer-height)
}
body #root>.top:has(.nav)+.app:not(.has-candidate,.profile-tab){
 padding-bottom:var(--footer-height)
}
body #root .inbox :is(.chat-link,.avatar-link,.date-link){
 touch-action:pan-y pinch-zoom;transition:none
}
body #root .inbox :is(.chat-link,.avatar-link,.date-link):active{
 scale:1;filter:none;transform:none
}

/* Discrete portrait controls shared by Discover, Profile and matched profiles. */
body #root>.app.discover-page:is(.has-candidate,.profile-tab),.match-profile{
 --decision-height:clamp(60px,8dvh,68px)
}
body #root>.app.has-candidate .swipe-actions.tour{
 display:flex;left:var(--bar-inset);right:var(--bar-inset);bottom:var(--bar-inset);
 width:auto;height:var(--decision-height);padding:0;gap:10px;pointer-events:auto
}
body #root>.app.has-candidate .swipe-actions.tour button.btn{
 flex:0 0 29%;height:100%;width:auto;min-width:0;font-size:17px;padding:0;border-radius:99px
}
body .tour button.journey{
 flex:1;position:relative;display:grid;place-items:center;height:100%;min-width:0;
 color:var(--ink);background:white;box-shadow:0 2px 10px #0002;border:0;border-radius:99px;
 font:inherit;font-size:17px;font-weight:600;padding:0;overflow:hidden;touch-action:none;
 cursor:pointer;user-select:none;-webkit-user-select:none;-webkit-touch-callout:none;
 scale:1!important;transition:none
}
.journey .progress-label{position:absolute;inset:0;display:flex;align-items:center;justify-content:center;gap:8px;pointer-events:none}
.journey .filled{background:var(--red);color:white;clip-path:inset(0 calc(100% - var(--fill)) 0 0)}
body .tour button.journey:not(.complete){
 cursor:grab;--thumb-center:calc(var(--decision-height) / 2 + (100% - var(--decision-height)) * var(--fraction))
}
.journey:not(.complete) .filled{
 inset:5px auto 5px 5px;width:calc(var(--thumb-center) - 5px);
 border-radius:99px 0 0 99px;clip-path:none
}
.journey.at-start .filled{visibility:hidden}
.profile-visual.exploring{touch-action:manipulation}
body .tour button.journey:not(.complete):active{cursor:grabbing}
.journey .slide-thumb{
 position:absolute;left:var(--thumb-center);transform:translateX(-50%);
 top:5px;height:calc(100% - 10px);aspect-ratio:1;display:grid;place-items:center;
 background:var(--red);border:2px solid white;border-radius:50%;pointer-events:none
}
.journey .slide-thumb svg{width:24px;height:24px;stroke:white;stroke-width:2.4;stroke-linecap:round;stroke-linejoin:round;fill:none}
.journey .like-goal{position:absolute;right:0;width:var(--decision-height);height:100%;display:grid;place-items:center;color:var(--red);pointer-events:none}
.journey .like-goal svg{fill:currentColor}
.journey.armed .like-goal{z-index:2;color:white}
.journey.armed .slide-thumb svg{visibility:hidden}
.journey .like-caption{display:flex;align-items:center;gap:8px}
@media(prefers-reduced-motion:no-preference){
 .journey.complete .filled{clip-path:none;border-radius:99px;animation:finishTrail 155ms cubic-bezier(.2,.75,.25,1) backwards}
 .journey.complete .like-caption{animation:revealLike 125ms ease-out 80ms backwards}
}
@keyframes finishTrail{
 from{inset:5px var(--trail-end,5px) 5px 5px}
 60%{inset:5px}
 to{inset:0}
}
@keyframes revealLike{from{opacity:0;transform:translateY(2px)}to{opacity:1;transform:none}}
.journey .token-heart{width:25px;height:25px;stroke:none}
body .tour button.journey:is(:hover,:active,:focus){filter:none;opacity:1}
body .tour button.journey.complete.like-press:active{filter:brightness(.89)}
.exploring .portrait-menu,.exploring .portrait-page{display:none}
.exploring .portrait-note{
 right:var(--edge-gap);
 box-shadow:0 -16px 42px 6px rgb(12 15 22 / 24%),0 3px 12px rgb(12 15 22 / 16%)
}
.exploring .portrait-note dt:first-child{padding-right:36px}
.profile-visual.exploring .portrait-tools{top:calc(var(--edge-gap) + 22px)}
.tour-bars{position:absolute;z-index:4;inset:20px 14px auto;display:flex;gap:4px;pointer-events:none}
.tour-bars i{height:3px;border-radius:3px;flex:1;background:#ffffff70;box-shadow:0 1px 3px #0003}
.tour-bars i.done{background:white}
.vacant .tour-bars i{background:var(--line);box-shadow:none}
.vacant .tour-bars i.done{background:var(--red)}
body .match-profile .tour{position:absolute;inset:auto 12px 12px;display:flex;height:var(--decision-height);z-index:6}
body .match-profile .profile-visual.exploring{--caption:calc(var(--decision-height) + 82px)}
body .match-profile .profile-visual.exploring .profile-caption{padding-bottom:calc(var(--decision-height) + 24px)}
@media(prefers-reduced-motion:no-preference){
 .exploring .portrait-note:not([hidden]){animation:reveal-up .18s ease-out}
 @keyframes reveal-up{from{opacity:.6;transform:translateY(5px)}to{opacity:1;transform:none}}
}
/* Keep app content out of browser selection and long-press menus. */
html,body,body *{-webkit-user-select:none!important;user-select:none!important;-webkit-touch-callout:none}
body :is(input,textarea,[contenteditable=true],[contenteditable=true] *){
 -webkit-user-select:text!important;user-select:text!important;-webkit-touch-callout:default
}
body :is(img,svg,a){-webkit-user-drag:none}
.inbox .conversation-list .match-row:is(.incoming,.sent){align-items:center;margin:8px 0;border:0;border-radius:16px;background:var(--redlight);padding:0 12px}
.inbox .conversation-list .match-row.sent{background:#f6f6f8}
.inbox .invite-action{flex:none;min-height:var(--ui-hit);padding:0 12px;border:0;border-radius:20px;background:var(--red);color:white;font:inherit;font-size:14px;font-weight:600}
.inbox .sent .invite-action{background:white;color:var(--ink)}
.inbox .invite-action:active{filter:brightness(.92)}
.inbox .chat-link .snippet,.inbox .date-link small{overflow:hidden;white-space:nowrap;text-overflow:ellipsis}
.inbox .date-link .details{min-width:0}
.inbox .match-row:is(.incoming,.sent) .chat-link{padding-right:8px}
.inbox .incoming .snippet{color:var(--red)}
@media(max-width:360px){
 .inbox .match-row:is(.incoming,.sent) .avatar{width:52px;height:52px}
 .inbox .invite-action{padding:0 9px}
}
body .conversation{grid-template-rows:auto minmax(0,1fr) auto}
body .conversation .chat-form{gap:8px}
.conversation .chat-form .input{flex:1;min-width:0}
.conversation .chat-calendar{position:relative;display:grid;place-items:center;flex:none;width:var(--ui-hit);height:var(--ui-hit);border-radius:50%;background:var(--surface);color:var(--ink);border:0;padding:0}
.conversation .chat-calendar svg{width:24px;height:24px;stroke:currentColor;stroke-linecap:round;stroke-linejoin:round;stroke-width:1.8;fill:none}
.chat-calendar.has-date:after{content:'';position:absolute;right:5px;top:5px;background:var(--red);width:8px;height:8px;border-radius:50%;border:2px solid white}
.chat-greeting{margin:auto;display:grid;justify-items:center;gap:14px;padding:16px 0;text-align:center;color:var(--ink);font-size:20px;overflow-wrap:anywhere}
.chat-greeting button{display:block;padding:0;background:none;border:0;border-radius:50%}
.chat-greeting button .avatar{width:clamp(72px,14dvh,104px);height:clamp(72px,14dvh,104px);font-size:28px;margin:0}
.chat-greeting button:active{opacity:.85}
body .conversation .bubble.mine{background:#fff0f2;color:var(--ink)}
body .conversation .bubble time{color:var(--muted);font-size:12px;opacity:1}
body .conversation .bubble.grouped{margin-bottom:-6px}
body .conversation .meetup-details{gap:6px}
body .conversation .meetup-details strong{font-size:15px;font-weight:400}
body .conversation .meetup-details div:first-child strong{font-size:17px;font-weight:600}
/* Discover */
#root .deck,#root .deck *,#root .deck *:not(.deck-card.pending-card)::before,#root .deck *::after,
body:has(.deck) #overlay *{animation:none!important;transition:none!important}
#root .deck{
 --deck-space:clamp(10px, 2.8vw, 16px);
 position:fixed;inset:var(--header-height) 0 var(--footer-height);grid-template-columns:minmax(0,1fr);overflow:hidden;
 display:grid;grid-template-rows:minmax(0,1fr) 60px;gap:var(--deck-space);
 --deck-width:var(--content-width);
 margin-inline:auto;max-width:calc(var(--deck-width) + 2 * var(--gutter) + env(safe-area-inset-left) + env(safe-area-inset-right));
 padding:0 calc(var(--gutter) + env(safe-area-inset-right)) 0 calc(var(--gutter) + env(safe-area-inset-left));
 background:#fff;color:var(--ink);font:inherit
}
@media(max-width:760px){#root .deck{--deck-width:488px}}
@media(max-width:520px) and (max-height:799px){#root .deck{--gutter:clamp(12px,2dvh,16px)}}
#root .deck button{
 appearance:none;border:0;margin:0;padding:0;display:grid;place-items:center;
 background:transparent;box-shadow:none;font:inherit;color:inherit;
 opacity:1!important;filter:none!important;transform:none!important;scale:1!important;
 touch-action:manipulation;-webkit-tap-highlight-color:transparent
}
.deck button::before,.deck button::after{content:none!important}
.deck svg{display:block;pointer-events:none}
.deck-card{position:relative;isolation:isolate;overflow:hidden;border-radius:20px;background:#f3f4f6;color:white;touch-action:manipulation;min-width:0}
.deck-card img{position:absolute;inset:0;width:100%;height:100%;object-fit:cover;pointer-events:none}
.deck-card [hidden]{display:none!important}
.deck-card{--shade-stops:rgba(0,0,0,.6),transparent 140px;--top-shade:linear-gradient(to bottom,var(--shade-stops));--card-shade:var(--top-shade)}
.deck>.deck-card{--card-shade:var(--top-shade),linear-gradient(to top,var(--shade-stops))}
.deck>.deck-card:has(.deck-info:not([hidden])){--card-shade:var(--top-shade)}
.deck-card::after{content:"";position:absolute;inset:0;background:var(--card-shade);pointer-events:none}
.deck-bars{position:absolute;z-index:1;inset:16px 16px auto;display:flex;gap:5px}
.deck-bars i{flex:1;height:4px;border-radius:4px;background:#fff6}
.deck-bars i.viewed{background:white}
.deck-name{position:absolute;z-index:1;inset:32px 60px auto 16px;font-size:var(--profile-name-size);font-weight:700;line-height:1.2;overflow:hidden;white-space:nowrap;text-overflow:ellipsis}
.deck-menu{position:absolute;z-index:2;top:22px;right:6px;width:var(--ui-hit);height:var(--ui-hit)}
.deck-info{margin:0;position:absolute;inset:auto 0 0;max-height:100%;padding:80px 16px 20px;overflow:auto;background:linear-gradient(to bottom,transparent,rgba(0,0,0,.62));line-height:1.4;overflow-wrap:anywhere}
.deck-info dt{font-size:14px;font-weight:400;color:#fffc}
.deck-info dd{margin:4px 0 0;font-size:24px;font-weight:600}
.deck-info dd+dt{margin-top:16px}
.deck-confirm{position:absolute;inset:0;z-index:3;display:grid;place-items:center;pointer-events:none}
.deck-actions{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1fr);gap:var(--deck-space)}
#root .deck-actions button{border-radius:20px;color:var(--ink);background:#eff0f3}
#root .deck-actions .held,#root .deck-actions button:not(.charge,.claim):active{background:#c4c8d0}
#root .deck-actions button{touch-action:none}
#root .deck-actions .charge{
 --level:0%;background:linear-gradient(to top,var(--berry-dark) var(--level),var(--berry) var(--level));
 display:flex;align-items:center;justify-content:center;gap:8px;font-weight:700;font-size:15px;
 touch-action:none;user-select:none;-webkit-user-select:none;-webkit-touch-callout:none
}
#root .deck-actions .charge svg{flex:none}
#root .deck-actions .charge.full{background:var(--berry-dark)}
#root .deck-actions .deck-edit{font-weight:700;font-size:16px}
.deck-empty{display:grid;align-content:center;justify-items:center;gap:16px;grid-row:1/-1}
.deck-empty strong{font-size:clamp(20px,5vw,24px);}
#root .deck-empty.caught{
 grid-row:1;min-height:0;border-radius:20px;background:#f4f5f7;color:var(--ink);
 text-align:center;padding:24px 18px;gap:0;overflow:auto;align-content:safe center
}
.caught .token-heart{display:block;width:48px;height:48px;margin-bottom:16px}
.caught h2{margin:0;max-width:100%;font-size:clamp(20px,5.6vw,24px);line-height:1.18;text-wrap:balance}
.caught p{margin:10px 0 0;max-width:32ch;font-size:16px;line-height:1.45;color:var(--muted);overflow-wrap:anywhere;text-wrap:balance}
@media(max-height:550px){.caught .token-heart{display:none}}
#root .deck-actions .revisit{grid-column:1/-1;font-size:16px;font-weight:650;background:#eff0f3}
#root .deck-actions .revisit:active{background:#dadbe1}
/* Common controls and typography across account, inbox and overlays. */
body{--control-radius:16px;--action-radius:16px;--action-height:50px;--panel-gap:16px}
body #root .app:is(.inbox,.discover-page)>.likes-heading{min-height:40px;gap:10px;margin:0 0 16px;align-items:center}
body #root .app .likes-heading h1{font-size:26px;line-height:1.2}
body #root .app .likes-count{min-width:30px;height:30px;font-size:14px}
body #root .app :is(.quiet-hero,.liked-person,.date-link,.meetup-card),body .settings .plan-info .plan-details{border-radius:20px}
body #root .inbox .conversation-list :is(.avatar-link,.chat-link){padding-block:12px}
body #root .inbox .chat-link .meta{overflow:hidden}
body #root .conversation .chat-form :is(.input,button.btn){height:var(--ui-hit);min-height:var(--ui-hit);border-radius:24px}
body #root .conversation .chat-form button.btn{width:var(--ui-hit);min-width:var(--ui-hit)}
body #root .conversation .chat-form .input{background:var(--surface);border:1px solid transparent;padding-inline:14px}
body #root .conversation .chat-form .input:focus{border-color:var(--red);background:white}
body #root .conversation .chat-form svg{width:24px;height:24px}
body :is(.app.settings,.dialog) .setting-row{min-height:56px;gap:12px;font-size:16px}
body :is(.auth-box,.setup,.dialog,.settings) :is(input:not([type=range],[type=checkbox],[type=radio],[type=file]),select,textarea){font-size:16px}
body :is(.auth-box,.setup,.dialog,.settings) :is(.btn,.choice button,.input:not(textarea)){min-height:var(--action-height)}
body :is(.dialog,.setup) :is(.choice button,.plan-options button,.setting-row){touch-action:manipulation}
body :is(.top,.conversation-head,.match-profile-top,.dialog) :is(.thread-back,.thread-menu,.close-icon,.settings-wheel,.location-filter){min-width:var(--ui-hit);min-height:var(--ui-hit);touch-action:manipulation}
body :is(.conversation-head,.match-profile-top,.header-actions,.dialog) button:is(.thread-back,.thread-menu,.close-icon,.settings-wheel,.location-filter):active svg{opacity:.58}
body .dialog .filters-title{align-items:center;gap:8px}
body .dialog :is(.filters-title,.plus-top) .close-icon{margin-block:0}
@media(max-width:360px){
 body #root .inbox .conversation-list .avatar-link{padding-right:8px}
 body .inbox .match-portrait .avatar{width:54px;height:54px}
 body #root .conversation .chat-form{gap:6px}
 body #root .conversation .chat-form .input{padding-inline:10px}
}

/* Generous touch targets for icon-only controls. */
:root{--icon-hit:56px;--profile-name-size:24px}
body :is(.top,.conversation-head,.match-profile-top,.dialog,.conversation)
 :is(button.thread-back,button.thread-menu,button.close-icon,button.settings-wheel,button.location-filter,button.chat-calendar),
body #root .deck button.deck-menu{
 min-width:var(--icon-hit);min-height:var(--icon-hit);
 width:var(--icon-hit);height:var(--icon-hit);
 display:grid;place-items:center;touch-action:manipulation
}
body .top .header-actions{min-width:var(--icon-hit)}
body .top .nav button[aria-current]{min-height:60px;touch-action:none}
body .choice button{min-height:56px;touch-action:manipulation}
body .top .header-actions .wallet{display:flex;align-items:center;justify-content:center;gap:6px;background:#fff0f2;color:var(--berry);border-radius:999px;padding:0 12px;height:36px;width:auto;font-size:16px;font-weight:750;font-variant-numeric:tabular-nums}
body .top .wallet svg{width:18px;height:18px}
#root .deck-actions .claim{background:var(--berry);color:white;font-weight:700;font-size:clamp(13px,3.8vw,16px);padding:0 4px}
#root .deck-actions .claim:disabled{background:#fff0f2;color:var(--berry-dark)}
.plus-content .wallet-title{display:flex;align-items:center;gap:8px;font-size:28px;font-weight:750;margin:12px 0}
.wallet-title svg{color:var(--berry);width:28px}

/* Keep controls and artwork stationary across viewport and keyboard changes. */
html,body{touch-action:manipulation}
html,body,#root,.top,.top *,button,button *{-webkit-user-select:none!important;user-select:none!important;-webkit-touch-callout:none}
input,textarea,[contenteditable=true]{-webkit-user-select:text!important;user-select:text!important}
button,.deck-card,.top .nav button[aria-current]{touch-action:manipulation}
.top .brand-mark,.top .nav svg{transform-origin:center!important;translate:none!important}
.top .brand-mark.pulse,.top .nav button[aria-current=page] svg,.top .nav .tap-pop{animation:none!important}
.auth,.auth-main{height:auto!important;max-height:none!important;overflow:visible!important}
.auth{min-height:100svh;align-items:center}
.auth-main{padding-block:24px!important}
#root .deck,.deck-card,.deck-card img{animation:none!important;transition:none!important}
.deck-card .deck-bars,.deck-card .deck-name{z-index:4}
.deck-card button.deck-menu{z-index:5}
.deck-card .deck-confirm:has(img)::before{content:"";position:absolute;inset:0;background:var(--card-shade);z-index:-1}
.deck-card .deck-confirm>img{z-index:-2}
.deck-card .deck-confirm>.deck-info{color:white;z-index:-1;pointer-events:none!important}
.deck-card .deck-confirm:has(>.deck-info)::before{background:var(--top-shade)}
.deck-card:has(.deck-confirm>.deck-info)>.deck-info{visibility:hidden}
.edit-head{margin-block:0!important}
body #root .edit-head + .setup.profile-editor,
#root .profile-editor #setup-form,
#root .profile-editor #setup-form > .setup-section:first-child{margin-top:0;padding-top:0}

body .top .header-actions .wallet .wallet-heart{display:grid;place-items:center;color:var(--berry)}
body .top .header-actions .wallet .wallet-heart svg{fill:var(--berry);color:var(--berry);width:19px;height:19px}
.likes-return{display:flex;align-items:center;gap:8px;font-weight:650;padding:0 16px}

/* Match the navigation rail to the profile and header at every breakpoint. */
body .top .nav{
 --nav-rail:min(var(--content-width),calc(100% - 2 * var(--gutter)));
 padding-inline:max(var(--gutter),calc((100% - var(--nav-rail)) / 2));
 grid-template-columns:repeat(4,minmax(0,1fr));
}
@media(max-width:760px){
 body .top .nav{--nav-rail:min(488px,calc(100% - 2 * var(--gutter)));padding-inline:max(var(--gutter),calc((100% - var(--nav-rail)) / 2))}
}

#root .deck-actions .claim{display:flex;align-items:center;justify-content:center;gap:7px;background:linear-gradient(to top,var(--berry) var(--level,0%),#fff0f2 var(--level,0%));color:var(--berry-dark);touch-action:none}
#root .deck-actions .claim:disabled,.shop-reward:disabled{background:#eff0f3;color:#777b85;opacity:1}
.shop-reward{display:flex;align-items:center;justify-content:center;gap:7px}
.shop-reward::before{content:"";width:21px;height:21px;background:currentColor;-webkit-mask:var(--gift-icon) center / contain no-repeat}
#root .deck-actions .claim::before{
 content:"";width:21px;height:21px;flex:none;background:currentColor;

 -webkit-mask:var(--gift-icon) center / contain no-repeat;

}
:root{ --gift-icon:url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24' fill='none' stroke='black' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round'%3E%3Crect x='3' y='8' width='18' height='4' rx='1'/%3E%3Cpath d='M5 12v9h14v-9M12 8v13M12 8C4 8 5 2 8 3c2 0 4 5 4 5Zm0 0c8 0 7-6 4-5-2 0-4 5-4 5Z'/%3E%3C/svg%3E");}
#root .deck-actions .claim::before{-webkit-mask:var(--gift-icon) center / contain no-repeat}

.likes-header{display:flex;align-items:center;gap:10px;min-width:0}
.likes-header strong{font-size:22px;white-space:nowrap}
.likes-header .thread-back{flex:none}

body .dialog:has(.heart-shop){max-width:440px}
body .dialog:has(.heart-shop) .plus-top{margin-bottom:20px}
body .dialog .heart-shop{display:grid;gap:0;padding:0;background:transparent;border:0}
body .dialog .heart-shop .wallet-title{margin:0;font-size:26px;line-height:1.2}
body .dialog .heart-shop .shop-reward{
 display:flex;align-items:center;justify-content:flex-start;gap:12px;width:100%;
 min-height:56px;padding:12px 16px;border:1px solid #f0ccd3;border-radius:14px;
 background:#fff2f4;color:var(--berry-dark);font-weight:700;text-align:left
}
body .dialog .heart-shop .shop-reward:disabled{background:#eff0f3;border-color:transparent;color:#777b85;opacity:1}
body .dialog .heart-shop .plan-options{display:grid;gap:8px;margin:0 0 16px}
body .dialog .heart-shop .plan-options button{min-height:48px;padding:10px 14px;border-radius:12px}
body .dialog .heart-shop>.btn{margin:0;min-height:48px;height:auto;white-space:normal;text-align:center;text-wrap:balance;padding:12px 14px;line-height:1.3}

#root .deck-actions button.claim:enabled{
 position:relative;isolation:isolate;overflow:hidden;background:var(--berry);
 color:white
}
#root .deck-actions button.claim:enabled .reward-fill{
 position:absolute;inset:0;pointer-events:none;background:var(--berry-dark);
 transform-origin:bottom;transform:scaleY(var(--reward-progress,0))
}
#root .deck-actions button.claim .gift-icon{
 position:relative;z-index:1;pointer-events:none;
 color:white
}
#root .deck-actions .claim:disabled{background:#eff0f3;color:#777b85}
#root .deck-actions .claim::before{width:28px;height:28px}

body .top .header-actions .wallet{
 flex-direction:row;gap:6px;background:transparent;border:0;
 border-radius:0;padding:0 6px;width:auto;color:var(--berry);
}
body .top .header-actions .wallet .wallet-heart svg{width:22px;height:22px}
body .top .header-actions .wallet:active{opacity:.7}

body .dialog .heart-shop .shop-reward{
 justify-content:center;text-align:center;touch-action:none;--level:0%;
 background:linear-gradient(to top,var(--berry-dark) var(--level),var(--red) var(--level));
 color:white;border:0;
}
body .dialog .heart-shop .shop-reward:disabled{background:#eff0f3;color:#777b85}

#root .deck-actions .claim::before,.shop-reward::before{display:none!important}
.gift-icon{width:24px;height:24px;flex:none}
#root .deck-actions .claim .gift-icon{width:30px;height:30px;color:inherit}
#root .deck-actions .claim:disabled,body .dialog .heart-shop .shop-reward:disabled{
 background:var(--redlight)!important;color:var(--berry-dark)!important;opacity:1
}
body .dialog .heart-shop .shop-reward:not(:disabled){background:var(--berry);color:white}
body .dialog .heart-shop .shop-reward:not(:disabled):active{background:var(--berry-dark)}

body #root .deck-actions .charge .token-heart{width:var(--ui-icon);height:var(--ui-icon);color:white}


.pack-count{display:inline-flex;align-items:center;gap:6px}
.pack-count .token-heart{width:20px;height:20px;color:var(--red)}

.settings-shop-label,.settings-shop-balance{display:inline-flex;align-items:center;gap:8px}
.settings-shop-label{gap:16px}
.settings-shop-balance{color:var(--red);font-weight:700;gap:4px}
.settings-shop-balance svg{width:17px;height:17px;color:var(--red)}

/* Shared controls keep the glyph centered independently of the hit area. */
body .top .nav{
 display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:0;
 padding-inline:max(0px,calc((100% - var(--nav-rail)) / 2));
}
body .top .nav button[aria-current]{width:100%;min-width:0;padding:0;display:grid;place-items:center}
body .top .nav button[aria-current] .nav-content{display:grid;place-items:center}
body #root .deck button.deck-menu{right:0;top:19px;padding:0}
body .top .likes-header{margin-left:-8px;gap:4px}
body .top .header-actions{right:0;gap:0;padding:0;align-items:center;justify-content:flex-end}
body .top .header-actions .wallet{min-width:var(--icon-hit);justify-content:flex-end;flex:none;height:var(--icon-hit);padding:0 2px 0 6px;font-size:18px;line-height:1}
body .top .header-actions .wallet .wallet-heart svg,
body :is(.conversation-head,.match-profile-top,.likes-header) button.thread-back svg,
body .dialog button.close-icon svg,body #root .deck button.deck-menu svg,
#root .deck-actions :is(.deck-edit,.claim) svg{width:var(--ui-icon);height:var(--ui-icon);display:block}
body :is(.conversation-head,.match-profile-top,.likes-header) button.thread-back,
body .dialog button.close-icon{padding:0;display:grid;place-items:center}
body .dialog .heart-shop .wallet-title{display:flex;align-items:center;justify-content:space-between;font-size:16px;gap:12px;margin:0 0 16px}
.heart-shop .shop-total{display:inline-flex;gap:6px;align-items:center;color:var(--red);font-size:18px;font-variant-numeric:tabular-nums}
.heart-shop .shop-total svg{width:20px;height:20px}
body .dialog .heart-shop :is(.shop-reward,.plan-options button,.btn){border-radius:14px;min-height:52px;gap:8px;font-variant-numeric:tabular-nums}
body .dialog .heart-shop>.btn:enabled{display:flex;align-items:center;justify-content:center;gap:6px;flex-wrap:wrap}
body .heart-shop .buy-count{display:inline-flex;align-items:center;gap:4px}
body .heart-shop .buy-count svg.token-heart{width:18px;height:18px;display:block}
body .heart-shop .buy-count svg.token-heart path{fill:white;stroke:white}
body .dialog .heart-shop>.btn:disabled{background:#eff0f3;color:#646570;opacity:1}
/* Press feedback starts on contact. Keep motion on icons only. */
body button,body [role=button],body [data-action]{transition-delay:0s!important;transition-duration:0s!important}
body #root .logo.wordmark{display:inline-block;white-space:nowrap;line-height:1.1;color:var(--ink);font-weight:800}
body #root .logo.wordmark svg{display:block;width:4.45em;height:.73em}
body #root .top:has(>.wordmark){grid-template-columns:minmax(0,1fr) auto}
body #root .top>.wordmark{grid-column:1;grid-row:1;justify-self:start;font-size:var(--profile-name-size)}
body #root .deck-actions .charge:active{filter:brightness(.97)}
@media(prefers-reduced-motion:no-preference){
 body #root .deck-actions .charge svg{transition:none}
}

html:has(#root>.entry),body:has(#root>.entry){overflow:hidden}
body #root > :is(.entry,.signup-flow){
 --entry-width:var(--content-width,488px);
 width:100%;max-width:calc(var(--entry-width) + 2 * var(--gutter));margin:0 auto;
 padding:var(--system-top) var(--gutter) calc(20px + env(safe-area-inset-bottom));
 box-sizing:border-box;line-height:1.4
}
body #root>.entry{height:100dvh;overflow-y:auto;overscroll-behavior-y:contain;scroll-padding-block:12px}

.welcome-hero{flex:1 0 260px;display:grid;align-content:center;justify-items:center;text-align:center;background:#f5f6f8;border-radius:20px;padding:24px 12px}
.welcome-hero p{margin:12px 0 0;font-size:17px;color:var(--muted);}
.welcome-actions{display:grid;grid-template-columns:1fr 1fr;gap:clamp(10px,2.8vw,16px)}
body #root :is(.entry,.signup-flow) button.btn.full{border:0;background:var(--berry);color:white;border-radius:20px;font-size:16px;font-weight:700;margin:0;min-height:56px;width:100%;padding:12px}
body #root .entry .welcome-actions button.btn{height:60px}
body #root :is(.entry,.signup-flow) .step-buttons button.btn.secondary{background:var(--secondary);color:var(--control-ink);border:0}
body #root :is(.entry,.signup-flow) button.btn.full:enabled:active{filter:brightness(.87)}
#root :is(.entry,.signup-flow) .entry-head{display:flex;align-items:center;gap:8px;height:var(--nav-height);margin:0 0 20px;padding:0}
#root .entry-head h1{font-size:var(--profile-name-size);font-weight:750;line-height:1.12;margin:0;flex:1;color:var(--ink)}
#root .entry-head .entry-back{display:grid;place-items:center;width:48px;height:48px;border:0;background:transparent;color:var(--control-ink);margin-left:-12px;padding:0}
#root .entry-head .entry-back svg{width:26px;height:26px;stroke:currentColor;stroke-width:1.9;fill:none;transform:rotate(180deg)}
#root .signup-flow .step-track{display:flex;gap:6px;margin:-10px 0 24px}
.step-track i{flex:1;height:4px;border-radius:4px;background:#e6e7ea}
.step-track i.done{background:var(--berry)}
#root .entry #auth-form{display:grid;gap:20px}
#root .entry #auth-form .field,#root .signup-flow .field{display:grid;gap:8px;margin:0}
#root .signup-flow .field{margin-bottom:18px}
#root :is(.entry,.signup-flow) .field>label{font-size:15px;font-weight:650;margin:0;color:var(--ink)}
#root :is(.entry,.signup-flow) .field :is(input:not([type=checkbox],[type=file]),textarea,select){display:block;box-sizing:border-box;background:#f5f6f8;color:var(--ink);margin:0;width:100%;border:1px solid transparent;border-radius:16px;min-height:52px;padding:12px 15px;font-size:16px}
#root :is(.entry,.signup-flow) .field .password-wrap input[type]{padding-right:78px}
#root :is(.entry,.signup-flow) .field :is(input,textarea,select):focus{background:white;border-color:var(--berry);outline:2px solid var(--redlight)}
#root .entry .auth-help{margin:6px auto 0}
#root .entry .mobile-notice{margin:16px auto 0}
#root .entry .notice:empty{display:none}
#root .signup-flow .setup-section[hidden],#root .signup-flow .consent[hidden]{display:none!important}
#root .signup-flow .setup-section.wizard-page{margin:0;padding:0 0 10px;border:none}
#root .signup-flow .wizard-page>h2{position:absolute;clip-path:inset(50%);width:1px;height:1px;overflow:hidden;margin:0}
/* One signup step per viewport. Only text fields and suggestion lists scroll. */
html:has(.signup-flow),body:has(.signup-flow){overflow:hidden;overscroll-behavior:none;scroll-behavior:auto}
body #root>.signup-flow{
 height:var(--signup-height,100dvh);min-height:0;display:flex;flex-direction:column;
 padding-bottom:calc(16px + env(safe-area-inset-bottom));margin-block:0
}
#root .signup-flow .entry-head{flex:none;margin-bottom:14px}
#root .signup-flow .entry-head h1{font-size:clamp(19px,5.6vw,24px)}
#root .signup-flow .step-track{flex:none;gap:4px;margin:0 0 24px}
#root .signup-flow #setup-form{display:flex;flex-direction:column;min-height:0;flex:1;gap:0;margin:0}
#root .signup-flow #setup-form .wizard-page{min-height:0;padding:0;margin:0;border:0}
#root .signup-flow .wizard-page .photos{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px;margin:0}
#root .signup-flow .photo-slot{min-width:0;height:auto;min-height:0;max-height:38dvh;padding:0;gap:4px;font-size:13px}
#root .signup-flow .wizard-page .field{margin:0 0 14px;gap:6px}
#root .signup-flow .field small:empty{display:none}
#root .signup-flow .wizard-page .field textarea.food-textarea{min-height:0;height:clamp(76px,13dvh,128px);line-height:1.35;resize:none;overflow-y:auto}
#root .signup-flow .choice{margin:0 0 12px;gap:10px}
#root .signup-flow .choice[aria-label=pay]{grid-template-columns:1fr}
#root .signup-flow .consent{font-size:16px;line-height:1.55;margin:0}
#root .signup-flow #notice{background:transparent;border:0;padding:0;color:#b51c36;margin:auto 0 12px;font-size:14px;line-height:1.3}
#root .signup-flow #notice:empty{display:block;height:0;min-height:0;padding:0;}
#root .signup-flow #setup-form .setup-submit{flex:none;margin:0;width:100%}
#root .signup-flow.compact{padding-bottom:8px}
#root .signup-flow.compact .entry-head{height:48px;margin:0}
#root .signup-flow.compact .step-track{margin:0 0 10px}
#root .signup-flow.compact .wizard-page .field{margin-bottom:8px;gap:3px}
#root .signup-flow.compact .wizard-page .field textarea.food-textarea{height:66px;padding-block:8px}
#root .signup-flow.compact .wizard-page .field input:not([type=file]){min-height:44px;height:44px;padding-block:6px}
#root .signup-flow.compact .choice button,#root .signup-flow.compact #setup-form .setup-submit{min-height:46px;padding-block:8px}
#root .signup-flow.compact .choice{gap:6px}
#root .signup-flow.compact .field-label{margin:0 0 8px}
#root .signup-flow.short .step-track{display:none}
#root .signup-flow.short .entry-head{height:44px}
#root .signup-flow.short #notice{margin-bottom:4px}
#root .signup-flow.short .city-picker [role=listbox]{max-height:clamp(44px,calc(var(--signup-height) - var(--system-top) - 146px),150px)}
#root .signup-flow.compact:not(.short) .city-picker [role=listbox]{max-height:min(180px,calc(var(--signup-height) - var(--system-top) - 260px))}

.entry .field input,#setup-form input[data-credential]{font-size:17px!important;min-height:52px;pointer-events:auto;touch-action:auto;-webkit-user-select:text!important;user-select:text!important;caret-color:var(--berry)}
.entry .auth-help{min-height:44px}
.entry footer{text-align:center;margin-top:18px}
.entry-brand{display:grid;justify-items:center;gap:10px;margin:10px auto 22px;font-size:32px;font-weight:800;}
.entry-brand svg{width:68px;height:68px}
#root .liked-grid .locked-like{display:grid;align-content:center;justify-items:center;gap:12px;overflow:hidden;isolation:isolate;position:relative;background:#535762;color:white;font-weight:650}
#root .locked-like:after{display:none}
#root .liked-grid .locked-like{grid-template:1fr auto / minmax(0,1fr);align-items:center;padding:10px;gap:0;cursor:default;box-sizing:border-box}
#root .locked-like .unlock-inline{width:100%;display:flex;align-items:center;justify-content:center;gap:5px;border:none;border-radius:12px;min-height:44px;padding:8px 2px;color:white;background:var(--berry);font-size:clamp(12px,3.5vw,15px);font-weight:700;line-height:1.2}
#root .locked-like .unlock-inline:active{background:var(--berry-dark)}
#root .unlock-inline svg.token-heart{display:block;width:17px;height:17px;flex:none}
#root .unlock-inline svg.token-heart path{fill:white;stroke:white}
#root .unlock-inline[aria-busy=true]{opacity:.7}
.locked-like span{display:inline-flex;align-items:center;justify-content:center;gap:6px}
.locked-like .token-heart{width:22px;height:22px}
.gift-flight{position:fixed;pointer-events:none;z-index:999999;width:42px;height:42px}
.gift-flight svg{width:100%;height:100%}
#root .deck-empty.caught button.invite{display:inline-flex;align-items:center;justify-content:center;gap:9px;margin-top:22px;background:#e3e5e9;color:var(--ink);padding:0 24px;min-height:50px;border:0;border-radius:16px;text-decoration:none;font-size:16px;font-weight:650}#root .deck-empty.caught button.invite:active{background:#c4c8d0}
#root .locked-like .lock-symbol{width:32px;height:32px;fill:none;stroke:white;stroke-width:1.8;stroke-linejoin:round;filter:drop-shadow(0 1px 3px #0003)}
#root .locked-like[aria-busy=true] .lock-symbol{opacity:.55}
body #root .locked-like::before{content:"";position:absolute;inset:-12%;background:var(--preview,linear-gradient(145deg,#938a83,#4f4951)) center/cover no-repeat;filter:blur(14px) brightness(.62);z-index:-1;pointer-events:none}
body #root .locked-like .pack-count{background:white;color:var(--ink);padding:5px 12px;border-radius:30px}
#root .deck[data-view="discover"] :is(.deck-card,.deck-card img,.deck-empty){
 transform:none!important;scale:none!important;animation:none!important;transition:none!important
}
html.signin-resizing:has(.deck[data-view="discover"]){
 --frame-gap:clamp(16px,calc(var(--signin-height) * .03),24px)
}
html.signin-resizing #root .deck[data-view="discover"]{
 bottom:auto;height:calc(var(--signin-height) - var(--header-height) - var(--footer-height));
 --gutter:var(--signin-gutter)
}
body .top .nav button[data-value=profile]{position:relative}
body #root .top>.tab-title{display:flex;align-items:center;gap:10px}
body #root .tab-title .likes-count{display:inline-grid;place-items:center;min-width:32px;height:32px;padding:0 7px;border-radius:99px}
body #root .app:is(.inbox,.discover-page)>.likes-heading{display:none}
body #root .deck-actions button{display:flex;align-items:center;justify-content:center;padding:0}
/* Use one icon box without changing the size of the touch targets. */
body #root :is(.top,.entry-head,.conversation-head,.deck-actions) button svg,
body #root .entry-head>.token-heart,body #overlay .match-profile-top button svg{
 display:block;flex:none;width:var(--ui-icon)!important;height:var(--ui-icon)!important;
 min-width:var(--ui-icon);max-width:none;max-height:none;margin:0
}
body #root .top .header-actions :is(.wallet-heart,.icon){
 display:grid;place-items:center;width:var(--ui-icon);height:var(--ui-icon);flex:none
}
body #root .deck-actions button svg{margin:0;transform:none!important;animation:none!important;transition:none!important}
body #root .deck-actions .charge{background:linear-gradient(to top,var(--berry-dark) var(--level),var(--berry) var(--level))}
body #root .deck-actions .charge:active{filter:none}
body #root .deck-actions button:has(.gift-icon){position:relative}
body #root .deck-card img{-webkit-user-drag:none;user-select:none}
body .dialog button.close-icon{margin-inline-end:-16px;min-width:48px;width:48px}
html,body,body *:not(input,textarea,[contenteditable=true]){-webkit-touch-callout:none;-webkit-user-select:none;user-select:none}
body input,body textarea{-webkit-user-select:text!important;user-select:text!important}
/* Shared Lucide controls. Small inline glyphs and decision feedback keep their own sizes. */
:root{--balance-size:18px;--nav-badge:13px}
body #root .top .wallet .wallet-count{min-width:1ch}
body #root .top :is(.tab-title .likes-count,.wallet .wallet-count){
 color:var(--berry);font-size:var(--balance-size);font-weight:700;line-height:1;font-variant-numeric:tabular-nums
}
body #root .top .nav button[aria-current]{position:relative}
body #root .match-portrait .invitation-badge,
body #root .top .nav button .invitation-badge,
body #root .top .nav button.gift-ready::after{
 box-sizing:border-box;position:absolute;top:calc(50% - 22px);left:calc(50% + 6px);
 width:var(--nav-badge);height:var(--nav-badge);padding:0;margin:0;
 border:2px solid white;border-radius:50%;pointer-events:none;
 display:grid;place-items:center;color:white;background:var(--berry);font-size:11px;font-weight:700;line-height:1;
}
body #root .match-portrait .invitation-badge{top:-3px;right:-3px;left:auto}
body #root .top .nav button.gift-ready::after{content:'';background:var(--berry)}
body #root .top .nav button .invitation-badge.wide{font-size:9px;}
body svg.ui-glyph{display:block;flex:none;width:var(--ui-icon);height:var(--ui-icon);fill:none;stroke:currentColor;stroke-width:1.9;stroke-linecap:round;stroke-linejoin:round}
body :is(#root,#overlay) svg.ui-glyph.row-arrow{width:var(--ui-icon)!important;height:var(--ui-icon)!important;stroke-width:1.9!important}
body #root :is(.top .nav button[aria-current],.header-actions,.deck-actions,.thread-menu,.deck-menu) svg.ui-glyph,
body #overlay button.close-icon svg.ui-glyph{width:var(--ui-icon);height:var(--ui-icon);fill:none;stroke:currentColor;stroke-width:1.9}
body .deck-confirm > svg{display:block;width:65px!important;height:65px!important}

body .dialog .options-title{display:flex;align-items:center;justify-content:space-between;margin:0 0 12px}
body .dialog .options-title~.setting-row>span{display:flex;align-items:center;gap:12px;text-align:left}
body .dialog .options-title~.setting-row .icon svg{width:22px;height:22px}
body #root :is(.invite,.replace-photo) svg.ui-glyph{width:20px;height:20px}
/* Align the visible X with the shop content while retaining a 48px target. */
body .dialog .plus-top button.close-icon{width:48px;min-width:48px;margin-inline-end:-16px}
body .dialog:has(.heart-shop) .plus-top{margin-bottom:12px}
/* Shared viewport and action rail for all portrait screens */
:root{--deck-space:clamp(10px,2.8vw,16px);--rail-height:84px;--rail-inset:12px;--rail-width:var(--content-width)}
@media(max-width:760px){:root{--rail-width:488px}}
@media(max-height:600px){:root{--rail-height:64px;--rail-inset:8px}}
body #root .deck:has(.deck-card,.deck-empty.caught),body #overlay .dialog .app.match-profile{
 display:grid;grid-template: minmax(0,1fr) / minmax(0,1fr);gap:0;
 position:fixed;inset:var(--header-height) 0 var(--footer-height);
 width:100%;height:auto;min-height:0;max-width:calc(var(--rail-width) + 2 * var(--gutter));margin:auto;
 padding:0 var(--gutter);overflow:visible;box-sizing:border-box
}
body #root .deck:has(.deck-card,.deck-empty.caught) .deck-actions,body #root .welcome-actions{
 grid-area:1/1;align-self:end;position:relative;z-index:4;gap:var(--rail-inset);
 margin:var(--rail-inset);height:var(--rail-height);grid-template-columns:repeat(2,minmax(0,1fr))
}
body #root :is(.deck-card,.welcome-hero),body #overlay .match-profile .deck-card{grid-area:1/1;min-height:0;width:100%;margin:0}
body #root .entry .welcome-hero{padding-bottom:calc(var(--rail-height) + 24px)}
body #root .entry .welcome-actions button.btn,body #root .deck:has(.deck-card,.deck-empty.caught) .deck-actions button{height:100%;border-radius:16px}
body #root .welcome #notice:empty{display:none}
body #root .welcome #notice:not(:empty){position:absolute;bottom:calc(var(--rail-height) + 28px);inset-inline:24px;text-align:center}
body #root .inbox :is(.date-link,.conversation-list .match-row),
body #root .deck:has(.deck-card,.deck-empty.caught) .deck-actions button{
 box-sizing:border-box;height:var(--rail-height);min-height:var(--rail-height)
}
body #root .inbox .conversation-list :is(.avatar-link,.chat-link){padding-block:0;align-items:center}
body #root .inbox .date-link{padding-block:0}
body #root .inbox .match-portrait .avatar{max-height:calc(var(--rail-height) - 12px);max-width:calc(var(--rail-height) - 12px)}
body #root .deck-card .deck-info{padding:48px 16px calc(var(--rail-height) + 28px);max-height:calc(100% - 68px);box-sizing:border-box}
body #root .deck-card .deck-info dd{font-size:clamp(17px,3dvh,24px)}
body #overlay .dialog:has(.match-profile){overflow:hidden;transform:none!important;animation:none!important}
body #overlay .app.match-profile .match-profile-top{position:absolute;inset:auto var(--gutter) 100%;height:var(--header-height);padding:var(--system-top) 0 0;margin:0;border:0;box-shadow:none;box-sizing:border-box}
body #overlay .app.match-profile .match-profile-top strong{font-size:var(--profile-name-size);line-height:1.15}
body #overlay .match-profile-top .thread-back{margin-left:-12px;margin-right:4px}
body #root .deck-actions button.claim:disabled > svg{display:none!important}
body #root .deck-actions button.claim:disabled .gift-time svg{color:inherit!important;width:var(--ui-icon)!important;height:var(--ui-icon)!important}
body #root .deck-actions button.claim:disabled .gift-time{display:flex;align-items:center;justify-content:center;gap:5px;padding:0 3px;font-size:clamp(12px,3.6vw,15px);white-space:nowrap}
body svg.token-heart path{fill:var(--berry);stroke:var(--berry);stroke-width:1.9;stroke-linejoin:round}
body #root .top .nav button[data-value=likes] .token-heart path{fill:none;stroke:currentColor}
body #root .deck-actions .charge .token-heart path{fill:white;stroke:white}
body #root .deck-empty.caught .token-heart path{fill:white;stroke:white}

body #root .deck-actions .claim .gift-time{padding:0 8px;font-weight:650;font-size:15px;line-height:1.3;text-wrap:balance;font-variant-numeric:tabular-nums}
body #root .deck-actions .claim:enabled .gift-time{display:none}
body #root .deck-actions .charge,body #root .deck-actions .claim{touch-action:none}
body #root .deck-actions .charge svg{scale:1!important}
body #root .top .header-actions .wallet{padding:0;gap:4px;min-width:48px}
body #root .top .header-actions :is(.settings-wheel,.location-filter){width:48px;min-width:48px}
:root{--balance-size:20px}
body :is(button,[role=button],[data-action]){touch-action:manipulation}
body .deck-card img[hidden]{display:block!important;visibility:hidden}
body .deck-card img{transition:none!important;animation:none!important}
body .dialog .match-pair,body .dialog .match-pair *{box-shadow:none!important;filter:none!important}
body #overlay .dialog:not(:has(.match-profile,.plus-top)){padding:clamp(18px,5vw,24px);border-radius:22px;width:min(100%,440px);box-sizing:border-box;max-height:calc(100dvh - var(--system-top) - env(safe-area-inset-bottom) - 36px);overflow-y:auto}
body #overlay .dialog :is(.filters-title,.options-title){display:flex;align-items:center;justify-content:space-between;margin:-6px 0 16px;gap:10px}
body #overlay .dialog :is(.filters-title,.options-title) h2{font-size:22px;line-height:1.2;margin:0;color:var(--ink)}
body #overlay .dialog button.close-icon{margin:0 -12px 0 0;width:48px;height:48px;flex:none}
body #location-form{display:grid;gap:14px;margin:0}
body #location-form .radius-block{margin:0;padding:16px;background:#f6f7f9}
body #location-form .radius-label{display:flex;align-items:center;justify-content:space-between;font-size:16px}
body #location-form .radius-block p{margin:4px 0 0;font-size:14px}
body #location-form .filter-track{margin:6px 0 0}
body #location-form .radius-ends{margin:0;font-size:13px}
body #location-form .filters-footer{margin:4px 0 0;display:grid;gap:12px}
body #location-form .filters-footer button.btn{min-height:52px;border-radius:16px}
body #root :is(.entry,.signup-flow) .field :is(input:not([type=checkbox],[type=file]),textarea,select){font-size:17px!important;background:white;border-color:#dadde3;box-shadow:none;transition:none;outline:none}
html:has(#root :is(.entry,.signup-flow)){overscroll-behavior:none;overflow-anchor:none}
body #root>.entry:has(#auth-form),body #root>.signup-flow{position:fixed;inset:0 0 auto;height:var(--signup-height,100dvh);margin-inline:auto}
body #root .entry.compact #auth-form{gap:10px}
body #root .entry.compact .entry-head{height:46px;margin-bottom:8px}
body #root .entry.compact footer{display:none}
body #root .deck-actions button[aria-label=Pass].held{background:#c4c8d0}
body #root .deck-actions :is(button[aria-label=Pass],button.deck-edit){background:white}
body #root .deck-actions :is(button[aria-label=Pass],button.deck-edit):active{background:#e4e5e9}
body #root .deck-actions button.charge{background:var(--berry)}
body #root .deck-actions .deck-edit:active,body #root .profile-editor button:active,
body #overlay .heart-shop button:enabled:active{transition:none;filter:brightness(.92)}
body #root .deck-actions button.charge:active,body #root .deck-actions button.claim:enabled:active{background:var(--berry-dark)}
body #overlay .dialog:has(.match-celebration){background:white;padding:24px}
body #overlay .match-celebration .match-choices .close-icon{top:8px;right:10px;margin:0}
body #overlay .match-celebration .match-pair{margin:18px auto 28px}
body #overlay .match-celebration .match-pair .avatar{width:clamp(72px,21vw,92px);height:clamp(72px,21vw,92px);border:3px solid white}
body #overlay .match-celebration .match-pair>img{width:46px;height:46px;padding:2px;bottom:-14px;animation:none}
body #overlay .match-celebration h2{color:var(--ink);font-size:26px;line-height:1.2;margin:0 0 8px}
body #overlay .match-celebration p{margin:0 auto 22px;line-height:1.4;color:var(--muted)}
body #overlay .match-celebration .match-choices button.btn{height:54px;border-radius:16px;margin:0;font-size:16px}
body :is(#root,#overlay) svg.ui-glyph{stroke-width:1.9!important;stroke-linecap:round;stroke-linejoin:round}
body #root .deck-card .deck-info{scroll-padding-bottom:calc(var(--rail-height) + 28px)}
body #root :is(.entry,.signup-flow) .field :is(input,textarea,select):focus{border-color:var(--berry)}
body #root .deck-card .deck-info:not([hidden]){pointer-events:auto}
body :is(#root,#overlay) .deck-card :is(.deck-name,.deck-bars){pointer-events:none}
body :is(#root,#overlay) .deck-card .deck-info{touch-action:pan-y;overscroll-behavior:none}
body #root .deck-card,body #overlay .match-profile .deck-card{touch-action:none;-webkit-tap-highlight-color:transparent}
body #overlay #location-form .filters-footer{position:static;padding:0;background:none;border:0;box-shadow:none}

body #root .top>.wordmark{white-space:nowrap}
@media(max-width:360px){body #root .top>.wordmark{font-size:21px}}

/* Fixed action rails and scrollable lists. */
body #root .deck-empty.caught{grid-area:1/1;width:100%;height:100%;padding:0;grid-template: minmax(0,1fr) calc(var(--rail-height) + 2 * var(--rail-inset)) / minmax(0,1fr);overflow:hidden}
.caught-content{display:grid;justify-items:center;align-content:safe center;width:100%;min-height:0;overflow:auto;padding:20px}
body #root .deck-actions .revisit{background:white}
body #root .deck-actions .revisit:active{background:#e3e5e9}
body #root .deck-actions :is(button[aria-label=Pass],button.charge,button.deck-edit,button.claim){box-shadow:none!important}
body #root .deck>.deck-confirm{z-index:3;pointer-events:none}
body #root .deck>.deck-actions{z-index:4}
body :is(.inbox,.settings,.liked-grid,.conversation-list,.dates-list,.settings-group,.setup-section,[role=listbox]) button,body button.setting-row{touch-action:pan-y!important}
body #root :is(.top,.nav,.header-actions,.deck-actions,.conversation-head,.settings,.inbox) button :is(svg.ui-glyph,svg.token-heart),body #overlay .setting-row .icon svg.ui-glyph{width:var(--ui-icon)!important;height:var(--ui-icon)!important;flex-shrink:0}
/* Keep the final card geometry while the first photo decodes. */
body #root .deck-card,body #root .deck-empty.caught{background-color:#f4f5f7}
body .deck-card.pending-card{background:transparent!important;box-shadow:none;pointer-events:none}
body .deck-card.pending-card::after{content:none}
.waiting-prices{position:relative;display:grid}
.waiting-prices>:is(.heart-shop,.double-likes){visibility:hidden;pointer-events:none}
body .deck-card.pending-card::before,.waiting-prices::before,body #root :is(.inbox,.liked-grid)[aria-busy=true]::before{
 content:'';visibility:visible;position:absolute;z-index:5;left:50%;top:50%;margin:-14px;width:28px;height:28px;
 box-sizing:border-box;border:3px solid #e6e6e9;border-top-color:#82828a;border-radius:50%;animation:loadingRing .8s linear infinite!important
}
body #root .liked-grid[aria-busy=true]::before{position:fixed}
@keyframes loadingRing{to{transform:rotate(360deg)}}
body .deck-card.pending-card>*,body .deck-card.pending-card+.deck-actions{visibility:hidden!important}
body #root :is(.avatar,.liked-person,.profile-photo):has(>img[data-await-photo]){background:#f4f5f7!important}
body #root .logo.wordmark:not(.tab-title){display:inline-flex;align-items:center;gap:.26em}
body #root .logo.wordmark svg.brand-mark{width:var(--ui-icon);height:var(--ui-icon);color:inherit;animation:none!important}
body #root .entry .brand-mark{color:var(--berry)}
body #root .caught-content .brand-mark{width:48px;height:48px;color:#000;margin-bottom:16px}
body #root .deck-actions [aria-label=Pass] svg.ui-glyph,body #root .deck-confirm svg.pass-marker{stroke-width:2.6!important}
body #root .locked-like .lock-symbol{position:absolute;top:50%;left:50%;transform:translate(-50%,-50%);pointer-events:none}
body #root .locked-like .unlock-inline{grid-row:2;position:relative}
body #root .top .nav button:is(.gift-ready)::after,body #root .top .nav button .invitation-badge{top:calc(50% - 18px);left:calc(50% + 6px)}
body #root .match-portrait .invitation-badge{right:0;top:0}
body #root .deck-card.pending-card{background:white!important}
body #root :is(.inbox,.liked-grid)[aria-busy=true]{visibility:hidden}
body #root>:is(.inbox,.likes-list,.settings-list){position:fixed;inset:var(--header-height) 0 var(--footer-height);height:auto;min-height:0;margin:0 auto;padding-block:0;overflow-y:auto;touch-action:pan-y;overscroll-behavior-y:contain;-webkit-overflow-scrolling:touch}
body #root :is(.inbox,.likes-list,.settings-list) button *{touch-action:pan-y!important}
body #root .conversation{bottom:auto;overflow:hidden}
body #root .conversation .chat-body{overflow-y:scroll;overscroll-behavior-y:contain;touch-action:pan-y}

body #root .conversation .chat-body{position:relative}
body #root .conversation .chat-form{position:relative;z-index:3;will-change:transform;transition:none!important;transform:translate3d(0,calc(-1 * var(--keyboard-lift,0px)),0);padding-block:8px calc(8px + env(safe-area-inset-bottom))}
body #root .conversation .chat-form :is(button.btn,button.chat-calendar){box-sizing:border-box;flex:0 0 var(--ui-hit);width:var(--ui-hit);height:var(--ui-hit);min-width:var(--ui-hit);min-height:var(--ui-hit);padding:0;border-radius:50%}
body #root .conversation .chat-form button svg.ui-glyph{width:var(--ui-icon);height:var(--ui-icon)}
body #root .chat-greeting button .avatar{width:96px;height:96px}
body #root .conversation .chat-body{scroll-padding-bottom:var(--keyboard-lift,0px)}
body #root .conversation .chat-body::after{content:"";position:absolute;top:100%;height:var(--keyboard-lift,0px);width:1px;pointer-events:none}
body #root .conversation .chat-body>:last-child:not(.chat-greeting){margin-bottom:var(--keyboard-lift,0px)}
body #root .deck-empty.caught{grid-template-rows:minmax(0,1fr)}
body #root .deck-empty.caught button.invite{width:min(100%,270px)}
body #root .deck-empty.caught button.invite + button.invite{margin-top:10px}
@media (hover:hover) and (pointer:fine){
 body #root .deck-empty.caught button.invite:hover:not(:active){background:#d6d9df}
}
body #root .deck-empty.caught button.invite:active{background:#c4c8d0}
body #root>.inbox{display:block;box-sizing:border-box;overflow-anchor:none;scroll-padding-top:0}
body #root>.inbox :is(.dates-list,.conversation-list){display:grid;grid-template-columns:minmax(0,1fr);align-content:start;margin:0;padding:0;height:auto}
body #root>.inbox .dates-list+.conversation-list{margin-top:20px}
body #root>.inbox :is(.dates-list,.conversation-list)>h2{margin:0 0 10px;padding:0}
body #root>.edit-head{position:fixed;top:var(--page-offset,0px);left:0;right:0;z-index:20;height:var(--header-height);background:white}
body #root>.edit-head+.profile-editor{position:fixed;inset:calc(var(--header-height) + var(--page-offset,0px)) 0 auto;height:calc(var(--layout-height,100dvh) - var(--header-height));overflow-y:auto;overscroll-behavior:none}
body #root>.entry:has(#auth-form),body #root>.signup-flow{top:var(--page-offset,0px);height:var(--layout-height,100dvh)}
body #root>.signup-flow #setup-form,body #root>.entry:has(#auth-form) #auth-form{min-height:0;overflow-y:auto}
body #root>.signup-flow #setup-form .wizard-page{flex-shrink:0}
body #root .signup-flow .step-buttons{position:static;background:white}
body:has(#root>.conversation,#root>.edit-head,#root>.signup-flow){overflow:hidden}
body #root .conversation{top:var(--page-offset,0px);height:var(--layout-height,100dvh)}
body #root .conversation .chat-form:focus-within{transition:none}
.keyboard-done{position:fixed;bottom:0;left:0;right:0;display:flex;justify-content:flex-end;background:#f6f6f8;border-top:1px solid #ddd;z-index:9999999}
.keyboard-done button{padding:12px 20px;color:var(--berry);background:none;font-weight:600;font-size:16px}
body #root>.edit-head+.profile-editor:focus-within{padding-bottom:calc(64px + var(--keyboard-cover,0px));overflow-anchor:none}
body #root .conversation .chat-calendar{background:var(--berry-soft,#fff2f4);color:var(--berry);border-radius:14px;display:grid;place-items:center}
body #root .conversation .chat-calendar:active{background:#ffdce3}
/* A stable layout viewport keeps the form still while the keyboard overlays it. */
html:has(#root>.entry),body:has(#root>.entry){overflow:hidden}
body #root>:is(.entry,.signup-flow){
 --entry-width:var(--content-width,488px);max-width:calc(var(--entry-width) + 2 * var(--gutter));
 display:flex;flex-direction:column;gap:0;position:fixed;inset:var(--page-offset,0px) 0 auto;
 height:var(--layout-height,100dvh);margin:0 auto;overflow-anchor:none;
 padding:var(--system-top) var(--gutter) calc(20px + env(safe-area-inset-bottom))
}
body #root :is(.entry,.signup-flow) .entry-head{flex:none;height:60px;margin:0 0 14px}
body #root :is(.entry,.signup-flow) .entry-head h1{font-size:24px;font-weight:750}
body #root .entry .welcome-hero{background:white;padding:0;flex:1;min-height:120px}
body #root .entry .entry-brand{margin:0;gap:12px}
body #root .entry.philosophy section{flex:1;overflow:auto}
.philosophy p{font-size:17px;line-height:1.55;margin:0 0 16px}
body #root :is(.entry,.signup-flow) .step-buttons{margin:0;gap:12px;height:auto;width:100%;align-self:stretch}
body #root :is(.entry,.signup-flow) .step-buttons button.btn{height:54px;min-height:54px;border-radius:16px;font-size:16px;font-weight:700}
body #root .entry #auth-form{gap:14px;align-content:start}
body #root :is(.entry,.signup-flow) :is(#setup-form,#auth-form){overflow-anchor:none;overscroll-behavior:none}
body #root .entry footer{margin-top:auto;padding-top:12px}
body #root>.entry:has(#auth-form){overflow:hidden}
body #root>.entry:has(#auth-form) #auth-form{flex:none;overflow:visible}
body #root .entry .login-content{min-height:0;overflow-y:auto;overscroll-behavior:none;overflow-anchor:none;padding:3px;margin:-3px}
body #root .entry .login-content::after{content:"";display:block;flex:none;height:var(--keyboard-cover,0px)}

body #root .signup-flow #setup-form:focus-within{scroll-padding-bottom:var(--keyboard-cover,0px)}
body #overlay .dialog:has(.heart-shop) .plus-top{margin:0;padding-block:6px}
body #overlay .dialog .heart-shop .plan-options{gap:8px;margin:0 0 12px}
body #overlay .heart-shop .plan-options button{touch-action:manipulation!important;transition:none!important}
body #root .step-buttons{display:grid;grid-template-columns:1fr 1fr;gap:12px;flex:none}
body #root .step-buttons button.btn{margin:0;min-width:0;min-height:52px;line-height:1.2;padding:10px 4px}
body #root .signup-flow .setup-header{justify-content:space-between}
/* Keep Settings independent of page scrolling in WKWebView. */
body #root>.settings-head:has(+.settings-list){
 position:fixed;inset:0 0 auto;height:var(--header-height);box-sizing:border-box
}
body #root>.settings-head+.app.settings-list{
 bottom:0;display:block;padding-bottom:calc(32px + env(safe-area-inset-bottom))
}
body #root>.app.likes-list{
 display:block;padding-block:0;overflow-y:scroll;overflow-x:hidden;overflow-anchor:none;
 overscroll-behavior-y:contain;scroll-behavior:auto;touch-action:pan-y
}
body #root>.app.likes-list>.discover-layout{display:block;height:auto;min-height:100%;overflow:visible}
body #root>.app.likes-list .liked-grid{touch-action:pan-y;overflow:visible}
@media(max-width:360px){body #root .top>.tab-title{gap:5px;font-size:20px}}

body #root :is(.philosophy,.signup-flow) :is(.entry-head,.setup-header) .brand-mark{color:var(--berry);width:var(--ui-icon);height:var(--ui-icon);flex:none;margin-left:auto}
body #root .deck-actions button.deck-edit svg.ui-glyph{scale:.91!important}
body #root>.app.inbox{scroll-behavior:auto;overflow-x:hidden;overflow-y:scroll;touch-action:pan-y}

body :is(.meetup-card,.chat-body,.settings-list,.likes-list,.profile-editor) button,body button[data-action="confirm-meetup-response"]{touch-action:pan-y!important}
/* Keep a new gesture on the current surface, including during momentum. */
#root :is(.profile-editor,.deck-info,.entry,.signup-flow,.login-content),#overlay .dialog{overscroll-behavior-y:contain}
/* Allow short lists to stretch without moving the outer document. */
body #root>.inbox>.inbox-content,body #root>.app.likes-list>.discover-layout{min-height:calc(100% + 1px)}
body #root .conversation .chat-body::before{content:"";position:absolute;inset:0 auto auto 0;height:calc(100% + 1px);width:1px;pointer-events:none}
html:has(#root > :is(.inbox,.likes-list,.settings-list,.conversation,.profile-editor)),body:has(#root > :is(.inbox,.likes-list,.settings-list,.conversation,.profile-editor)){overflow:hidden}
/* Keyboard focus follows the glyph. Keep outlines for text and forced colors. */
@media (forced-colors: none){
 html:not(.native-app) body :is(#root,#overlay) :is(button,a,[role="button"]):is(.nav button,.wallet,.deck-actions button,.deck-menu,.chat-calendar,.chat-form button,.close-icon,:has(> .icon:only-child),[aria-label]:has(svg):not(.btn,.unlock-inline,.thread-person)):focus-visible{
  outline:none;
  --focus-icon:var(--berry);
 }
 html:not(.native-app) body :is(#root,#overlay) button:is(.charge,.claim,.chat-form button[type=submit]):focus-visible{
  --focus-icon:white;
 }
 html:not(.native-app) body :is(#root,#overlay) :is(button,a,[role="button"]):is(.nav button,.wallet,.deck-actions button,.deck-menu,.chat-calendar,.chat-form button,.close-icon,:has(> .icon:only-child),[aria-label]:has(svg):not(.btn,.unlock-inline,.thread-person)):focus-visible svg{
  color:var(--focus-icon)!important;
  scale:1.14!important;
 }
 html:not(.native-app) #overlay .dialog button.close-icon:focus-visible svg{background:transparent;box-shadow:none}
}
/* FoodDate typeface
Copyright 2014 The Nunito Project Authors (https://github.com/googlefonts/nunito)

This Font Software is licensed under the SIL Open Font License, Version 1.1.
This license is copied below, and is also available with a FAQ at:
http://scripts.sil.org/OFL


-----------------------------------------------------------
SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007
-----------------------------------------------------------

PREAMBLE
The goals of the Open Font License (OFL) are to stimulate worldwide
development of collaborative font projects, to support the font creation
efforts of academic and linguistic communities, and to provide a free and
open framework in which fonts may be shared and improved in partnership
with others.

The OFL allows the licensed fonts to be used, studied, modified and
redistributed freely as long as they are not sold by themselves. The
fonts, including any derivative works, can be bundled, embedded, 
redistributed and/or sold with any software provided that any reserved
names are not used by derivative works. The fonts and derivatives,
however, cannot be released under any other type of license. The
requirement for fonts to remain under this license does not apply
to any document created using the fonts or their derivatives.

DEFINITIONS
"Font Software" refers to the set of files released by the Copyright
Holder(s) under this license and clearly marked as such. This may
include source files, build scripts and documentation.

"Reserved Font Name" refers to any names specified as such after the
copyright statement(s).

"Original Version" refers to the collection of Font Software components as
distributed by the Copyright Holder(s).

"Modified Version" refers to any derivative made by adding to, deleting,
or substituting -- in part or in whole -- any of the components of the
Original Version, by changing formats or by porting the Font Software to a
new environment.

"Author" refers to any designer, engineer, programmer, technical
writer or other person who contributed to the Font Software.

PERMISSION & CONDITIONS
Permission is hereby granted, free of charge, to any person obtaining
a copy of the Font Software, to use, study, copy, merge, embed, modify,
redistribute, and sell modified and unmodified copies of the Font
Software, subject to the following conditions:

1) Neither the Font Software nor any of its individual components,
in Original or Modified Versions, may be sold by itself.

2) Original or Modified Versions of the Font Software may be bundled,
redistributed and/or sold with any software, provided that each copy
contains the above copyright notice and this license. These can be
included either as stand-alone text files, human-readable headers or
in the appropriate machine-readable metadata fields within text or
binary files as long as those fields can be easily viewed by the user.

3) No Modified Version of the Font Software may use the Reserved Font
Name(s) unless explicit written permission is granted by the corresponding
Copyright Holder. This restriction only applies to the primary font name as
presented to the users.

4) The name(s) of the Copyright Holder(s) or the Author(s) of the Font
Software shall not be used to promote, endorse or advertise any
Modified Version, except to acknowledge the contribution(s) of the
Copyright Holder(s) and the Author(s) or with their explicit written
permission.

5) The Font Software, modified or unmodified, in part or in whole,
must be distributed entirely under this license, and must not be
distributed under any other license. The requirement for fonts to
remain under this license does not apply to any document created
using the Font Software.

TERMINATION
This license becomes null and void if any of the above conditions are
not met.

DISCLAIMER
THE FONT SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO ANY WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT
OF COPYRIGHT, PATENT, TRADEMARK, OR OTHER RIGHT. IN NO EVENT SHALL THE
COPYRIGHT HOLDER BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
INCLUDING ANY GENERAL, SPECIAL, INDIRECT, INCIDENTAL, OR CONSEQUENTIAL
DAMAGES, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
FROM, OUT OF THE USE OR INABILITY TO USE THE FONT SOFTWARE OR FROM
OTHER DEALINGS IN THE FONT SOFTWARE.
*/
@font-face{font-family:'Nunito';font-weight:200 900;src:url(data:font/woff2;base64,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) format('woff2')}
body,button,input,select,textarea,.logo,[role="heading"],h1,h2,h3,h4,h5,h6{font-family:'Nunito',Arial,sans-serif!important}
body #root .entry.philosophy p{font-size:17px;line-height:1.55;margin:0 0 16px;text-wrap:pretty;color:#38383f}
body #root .entry.philosophy p:last-child{font-weight:700;color:var(--ink)}
</style>
</head><body><div id="root"></div><div id="overlay"></div>
<script>
// Allow native editing and paste without exporting selected content.
for(const type of ['copy','cut','dragstart']){
 document.addEventListener(type,event=>event.preventDefault(),true);
}
for(const type of ['selectstart','contextmenu']){
 document.addEventListener(type,event=>{
  if(!event.target.closest?.('input,textarea,[contenteditable=true]'))event.preventDefault();
 },true);
}
</script>
<script>
// Supabase public client configuration.
// Never put a service_role key in a browser.
const SUPABASE_URL = 'https://smbhvwlptbxccblivlos.supabase.co';
const SUPABASE_KEY = 'sb_publishable_L32LmPK0WK5QzE6j688_NA_muQAMtvS';
const SUPPORT_EMAIL = 'support@fooddate.app';
const OPERATOR = 'Silvan Parodi';
const OPERATOR_ADDRESS = 'Hinkel 26, CH-6416 Steinerberg, Switzerland';
const SITE_DOMAIN = 'fooddate.app';
</script>
<script type="module">
const root=document.getElementById('root'), overlay=document.getElementById('overlay');
let db=null, user=null, profile=null, draft=null, step=0, page='discover', editing=false, authTab='login', candidates=[], candidateIndex=0, photoIndex=0, matches=[], currentMatch=null, messages=[], meetups=[], poll=null, toastTimer, loading=false, generation=0;
const E=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const photoLinks=new Map();
const imgURL=path=>/^data:image\/(jpeg|png|webp);base64,[A-Za-z0-9+/=]+$/.test(path||'')?E(path):E(photoLinks.get(path)?.url||'');
async function preparePhotos(people){
 const now=Date.now(), owner=user?.id;
 for(const [path,item] of photoLinks)if(item.until<=now)photoLinks.delete(path);
 const paths=[...new Set(people.flatMap(p=>p?.photos||[]))].filter(path=>!photoLinks.has(path)&&/^[0-9a-f-]{36}\/[0-9a-f-]{36}\.jpg$/i.test(path));
 for(let i=0;i<paths.length;i+=40){
  const {data,error:err}=await db.storage.from('profile-photos').createSignedUrls(paths.slice(i,i+40),3600);
  if(owner!==user?.id)return;
  if(err){console.warn('Photo links unavailable');continue}
  for(const item of data||[])if(item.signedUrl&&item.path)photoLinks.set(item.path,{url:item.signedUrl,until:now+3300000});
 }
}

// Likes retain their own currency symbol.
function heartIcon(style='token-heart'){
 return `<svg class="${style}" viewBox="0 -0.6 24 24" aria-hidden="true"><path d="M12 5.55 10.85 4.4A5.25 5.25 0 0 0 3.4 11.85L11.32 19.77Q12 20.45 12.68 19.77L20.6 11.85A5.25 5.25 0 0 0 13.15 4.4Z"/></svg>`;
}
const brandMark=()=>`<svg class="brand-mark" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" stroke="none" aria-hidden="true"><path fill="#12965D" d="M5 8 4 2.6 9 3.6 12 .25 15 3.6 20 2.6 19 8 12 11Z"/><path fill="#ED2448" transform="translate(0 3) scale(1 1.025)" d="M12 5.55 10.85 4.4A5.25 5.25 0 0 0 3.4 11.85L11.32 19.77Q12 20.45 12.68 19.77L20.6 11.85A5.25 5.25 0 0 0 13.15 4.4Z"/><path fill="white" d="M7 9.45l1 1.35-1 1.35-1-1.35Z M12 9.45l1 1.35-1 1.35-1-1.35Z M17 9.45l1 1.35-1 1.35-1-1.35Z M9.5 13.45l1 1.35-1 1.35-1-1.35Z M14.5 13.45l1 1.35-1 1.35-1-1.35Z M12 17.45l1 1.35-1 1.35-1-1.35Z"/></svg>`;
/* Lucide 0.468.0, 24-unit grid.
ISC License

Copyright (c) for portions of Lucide are held by Cole Bemis 2013-2022 as part of Feather (MIT). All other copyright (c) for Lucide are held by Lucide Contributors 2022.

Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted, provided that the above
copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
*/
const ico={
 "settings": "<path d=\"M12.22 2h-.44a2 2 0 0 0-2 2v.18a2 2 0 0 1-1 1.73l-.43.25a2 2 0 0 1-2 0l-.15-.08a2 2 0 0 0-2.73.73l-.22.38a2 2 0 0 0 .73 2.73l.15.1a2 2 0 0 1 1 1.72v.51a2 2 0 0 1-1 1.74l-.15.09a2 2 0 0 0-.73 2.73l.22.38a2 2 0 0 0 2.73.73l.15-.08a2 2 0 0 1 2 0l.43.25a2 2 0 0 1 1 1.73V20a2 2 0 0 0 2 2h.44a2 2 0 0 0 2-2v-.18a2 2 0 0 1 1-1.73l.43-.25a2 2 0 0 1 2 0l.15.08a2 2 0 0 0 2.73-.73l.22-.39a2 2 0 0 0-.73-2.73l-.15-.08a2 2 0 0 1-1-1.74v-.5a2 2 0 0 1 1-1.74l.15-.09a2 2 0 0 0 .73-2.73l-.22-.38a2 2 0 0 0-2.73-.73l-.15.08a2 2 0 0 1-2 0l-.43-.25a2 2 0 0 1-1-1.73V4a2 2 0 0 0-2-2z\" /> <circle cx=\"12\" cy=\"12\" r=\"3\" />",
 "pin": "<path d=\"M20 10c0 4.993-5.539 10.193-7.399 11.799a1 1 0 0 1-1.202 0C9.539 20.193 4 14.993 4 10a8 8 0 0 1 16 0\" /> <circle cx=\"12\" cy=\"10\" r=\"3\" />",
 "discover": "<circle cx=\"11\" cy=\"11\" r=\"8\" /> <path d=\"m21 21-4.3-4.3\" />",
 "filters": "<line x1=\"21\" x2=\"14\" y1=\"4\" y2=\"4\" /> <line x1=\"10\" x2=\"3\" y1=\"4\" y2=\"4\" /> <line x1=\"21\" x2=\"12\" y1=\"12\" y2=\"12\" /> <line x1=\"8\" x2=\"3\" y1=\"12\" y2=\"12\" /> <line x1=\"21\" x2=\"16\" y1=\"20\" y2=\"20\" /> <line x1=\"12\" x2=\"3\" y1=\"20\" y2=\"20\" /> <line x1=\"14\" x2=\"14\" y1=\"2\" y2=\"6\" /> <line x1=\"8\" x2=\"8\" y1=\"10\" y2=\"14\" /> <line x1=\"16\" x2=\"16\" y1=\"18\" y2=\"22\" />",
 "matches": "<path d=\"M14 9a2 2 0 0 1-2 2H6l-4 4V4a2 2 0 0 1 2-2h8a2 2 0 0 1 2 2z\" /> <path d=\"M18 9h2a2 2 0 0 1 2 2v11l-4-4h-6a2 2 0 0 1-2-2v-1\" />",
 "profile": "<path d=\"M18 20a6 6 0 0 0-12 0\" /> <circle cx=\"12\" cy=\"10\" r=\"4\" /> <circle cx=\"12\" cy=\"12\" r=\"10\" />",
 "pass": "<path d='M20 4 4 20M4 4l16 16' />",
 "x": "<path d=\"M18 6 6 18\" /> <path d=\"m6 6 12 12\" />",
 "send": "<path d=\"m5 12 7-7 7 7\" /> <path d=\"M12 19V5\" />",
 "arrow": "<path d=\"m9 18 6-6-6-6\" />",
 "more": "<circle cx=\"12\" cy=\"12\" r=\"1\" /> <circle cx=\"19\" cy=\"12\" r=\"1\" /> <circle cx=\"5\" cy=\"12\" r=\"1\" />",
 "edit": "<path d=\"M21.174 6.812a1 1 0 0 0-3.986-3.987L3.842 16.174a2 2 0 0 0-.5.83l-1.321 4.352a.5.5 0 0 0 .623.622l4.353-1.32a2 2 0 0 0 .83-.497z\" /> <path d=\"m15 5 4 4\" />",
 "gift": "<rect x=\"3\" y=\"8\" width=\"18\" height=\"4\" rx=\"1\" /> <path d=\"M12 8v13\" /> <path d=\"M19 12v7a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2v-7\" /> <path d=\"M7.5 8a2.5 2.5 0 0 1 0-5A4.8 8 0 0 1 12 8a4.8 8 0 0 1 4.5-5 2.5 2.5 0 0 1 0 5\" />",
 "lock": "<circle cx=\"12\" cy=\"16\" r=\"1\" /> <rect x=\"3\" y=\"10\" width=\"18\" height=\"12\" rx=\"2\" /> <path d=\"M7 10V7a5 5 0 0 1 10 0v3\" />",
 "share": "<path d=\"M4 12v8a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-8\" /> <polyline points=\"16 6 12 2 8 6\" /> <line x1=\"12\" x2=\"12\" y1=\"2\" y2=\"15\" />",
 "calendar": "<path d=\"M8 2v4\" /> <path d=\"M16 2v4\" /> <path d=\"M21 13V6a2 2 0 0 0-2-2H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h8\" /> <path d=\"M3 10h18\" /> <path d=\"M16 19h6\" /> <path d=\"M19 16v6\" />",
 "card": "<rect width=\"20\" height=\"14\" x=\"2\" y=\"5\" rx=\"2\" /> <line x1=\"2\" x2=\"22\" y1=\"10\" y2=\"10\" />",
 "cutlery": "<path d=\"M3 2v7c0 1.1.9 2 2 2h4a2 2 0 0 0 2-2V2\" /> <path d=\"M7 2v20\" /> <path d=\"M21 15V2a5 5 0 0 0-5 5v6c0 1.1.9 2 2 2h3Zm0 0v7\" />",
 "hide": "<path d=\"M10.733 5.076a10.744 10.744 0 0 1 11.205 6.575 1 1 0 0 1 0 .696 10.747 10.747 0 0 1-1.444 2.49\" /> <path d=\"M14.084 14.158a3 3 0 0 1-4.242-4.242\" /> <path d=\"M17.479 17.499a10.75 10.75 0 0 1-15.417-5.151 1 1 0 0 1 0-.696 10.75 10.75 0 0 1 4.446-5.143\" /> <path d=\"m2 2 20 20\" />",
 "report": "<path d=\"M4 15s1-1 4-1 5 2 8 2 4-1 4-1V3s-1 1-4 1-5-2-8-2-4 1-4 1z\" /> <line x1=\"4\" x2=\"4\" y1=\"22\" y2=\"15\" />"
};
function glyph(key,extra=''){
 const view='0 0 24 24';
 return `<svg class="ui-glyph ${extra}" viewBox="${view}" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">${ico[key]}</svg>`;
}
const icon=n=>n==='heart'?heartIcon():`<span class="icon">${glyph(n)}</span>`;
const payLabels={pay:'I like to pay',notpay:'I prefer my date to pay',any:'Doesn’t matter'};
const genderLabels={woman:'Woman',man:'Man',nonbinary:'Non-binary',other:'Other',all:'Everyone'};



let signupOpen=false, credentials={email:'',password:'',consent:false}, setupBusy=false, photoBusy=false;
const blank=()=>({name:'',birthdate:'',gender:'',want:'',country:'',city:'',likes:[],dislikes:[],pay:'',photos:[]});
const countries=["Afghanistan", "Albania", "Algeria", "American Samoa", "Andorra", "Angola", "Anguilla", "Antarctica", "Antigua & Barbuda", "Argentina", "Armenia", "Aruba", "Australia", "Austria", "Azerbaijan", "Åland Islands", "Bahamas", "Bahrain", "Bangladesh", "Barbados", "Belarus", "Belgium", "Belize", "Benin", "Bermuda", "Bhutan", "Bolivia", "Bosnia & Herzegovina", "Botswana", "Bouvet Island", "Brazil", "British Indian Ocean Territory", "British Virgin Islands", "Brunei", "Bulgaria", "Burkina Faso", "Burundi", "Cabo Verde", "Cambodia", "Cameroon", "Canada", "Caribbean Netherlands", "Cayman Islands", "Central African Republic", "Chad", "Chile", "China", "Christmas Island", "Cocos (Keeling) Islands", "Colombia", "Comoros", "Cook Islands", "Costa Rica", "Côte d’Ivoire", "Croatia", "Cuba", "Curaçao", "Cyprus", "Czechia", "Democratic Republic of the Congo", "Denmark", "Djibouti", "Dominica", "Dominican Republic", "Ecuador", "Egypt", "El Salvador", "Equatorial Guinea", "Eritrea", "Estonia", "Eswatini", "Ethiopia", "Falkland Islands", "Faroe Islands", "Fiji", "Finland", "France", "French Guiana", "French Polynesia", "French Southern Territories", "Gabon", "Gambia", "Georgia", "Germany", "Ghana", "Gibraltar", "Greece", "Greenland", "Grenada", "Guadeloupe", "Guam", "Guatemala", "Guernsey", "Guinea", "Guinea-Bissau", "Guyana", "Haiti", "Heard & McDonald Islands", "Honduras", "Hong Kong", "Hungary", "Iceland", "India", "Indonesia", "Iran", "Iraq", "Ireland", "Isle of Man", "Israel", "Italy", "Jamaica", "Japan", "Jersey", "Jordan", "Kazakhstan", "Kenya", "Kiribati", "Kosovo", "Kuwait", "Kyrgyzstan", "Laos", "Latvia", "Lebanon", "Lesotho", "Liberia", "Libya", "Liechtenstein", "Lithuania", "Luxembourg", "Macao", "Madagascar", "Malawi", "Malaysia", "Maldives", "Mali", "Malta", "Marshall Islands", "Martinique", "Mauritania", "Mauritius", "Mayotte", "Mexico", "Micronesia", "Moldova", "Monaco", "Mongolia", "Montenegro", "Montserrat", "Morocco", "Mozambique", "Myanmar", "Namibia", "Nauru", "Nepal", "Netherlands", "New Caledonia", "New Zealand", "Nicaragua", "Niger", "Nigeria", "Niue", "Norfolk Island", "North Korea", "North Macedonia", "Northern Mariana Islands", "Norway", "Oman", "Pakistan", "Palau", "Palestine", "Panama", "Papua New Guinea", "Paraguay", "Peru", "Philippines", "Pitcairn Islands", "Poland", "Portugal", "Puerto Rico", "Qatar", "Republic of the Congo", "Réunion", "Romania", "Russia", "Rwanda", "Samoa", "San Marino", "Saudi Arabia", "São Tomé & Príncipe", "Senegal", "Serbia", "Seychelles", "Sierra Leone", "Singapore", "Sint Maarten", "Slovakia", "Slovenia", "Solomon Islands", "Somalia", "South Africa", "South Georgia & South Sandwich Islands", "South Korea", "South Sudan", "Spain", "Sri Lanka", "St. Barthélemy", "St. Helena", "St. Kitts & Nevis", "St. Lucia", "St. Martin", "St. Pierre & Miquelon", "St. Vincent & Grenadines", "Sudan", "Suriname", "Svalbard & Jan Mayen", "Sweden", "Switzerland", "Syria", "Taiwan", "Tajikistan", "Tanzania", "Thailand", "Timor-Leste", "Togo", "Tokelau", "Tonga", "Trinidad & Tobago", "Tunisia", "Turkmenistan", "Turks & Caicos Islands", "Tuvalu", "Türkiye (Turkey)", "U.S. Outlying Islands", "U.S. Virgin Islands", "Uganda", "Ukraine", "United Arab Emirates", "United Kingdom", "United States", "Uruguay", "Uzbekistan", "Vanuatu", "Vatican City", "Venezuela", "Vietnam", "Wallis & Futuna", "Western Sahara", "Yemen", "Zambia", "Zimbabwe"].filter(c=>!['Antarctica','Bouvet Island','Heard & McDonald Islands','U.S. Outlying Islands'].includes(c));
// Never show floating developer messages. Feedback needed for an action
// stays inside its current form or dialog.
function inlineFeedback(t,host){
 if(!host||!t)return;
 host=host.querySelector(':scope > .plus-content')||host;
 let note=host.querySelector(':scope > .inline-feedback');
 if(!note){
  note=document.createElement('p');note.className='inline-feedback';
  note.setAttribute('role','status');host.append(note);
 }
 note.textContent=t;
}
function toast(t){
 // Routine background events and confirmations do not interrupt the screen.
 const dialog=overlay.querySelector('.dialog');
 if(dialog)inlineFeedback(t,dialog);
}
function error(t){
 const n=document.getElementById('notice');
 if(n){n.textContent=t;return}
 const host=overlay.querySelector('.dialog')||
  document.activeElement?.closest('form')||root.querySelector('main:not(.deck)');
 inlineFeedback(t,host);
}
const photoDecodes=new WeakMap();
function prepareListImages(container,previews=[]){
 if(!container)return;
 const images=[...container.querySelectorAll('img[data-await-photo]')];
 if(!images.length&&!previews.length)return;
 container.setAttribute('aria-busy','true');
 const show=()=>container.removeAttribute('aria-busy');
 const timeout=setTimeout(show,6000);
 Promise.allSettled([...images.map(revealPhoto),...previews]).then(()=>{clearTimeout(timeout);show()});
}
function revealPhoto(img){
 if(photoDecodes.has(img))return photoDecodes.get(img);
 const group=img.closest('.liked-grid,.inbox,.profile-photo');
 const photos=group?[...group.querySelectorAll('img[data-await-photo]')].filter(p=>!photoDecodes.has(p)):[img];
 const jobs=photos.map(async photo=>{
  photo.loading='eager';
  try{
   if(photo.decode)await photo.decode();
   else if(!photo.complete)await new Promise(resolve=>{
    photo.addEventListener('load',resolve,{once:true});
    photo.addEventListener('error',resolve,{once:true});
   });
  }catch{}
  if(!photo.naturalWidth)photo.remove();
 });
 const result=Promise.all(jobs).then(()=>{
  for(const photo of photos)photo.removeAttribute('data-await-photo');
 });
 for(const photo of photos)photoDecodes.set(photo,result);
 return result;
}
document.addEventListener('load',e=>{
 const img=e.target;
 if(img.matches?.('img[data-await-photo]'))void revealPhoto(img);
},true);
function avatar(p){
 return `<div class="avatar">${E(p?.name?.[0]||'?')}${p?.photos?.[0]&&imgURL(p.photos[0])?`<img data-await-photo decoding="async" src="${imgURL(p.photos[0])}" alt="" onerror="this.remove()">`:''}</div>`}
function logo(){return '<span class="logo wordmark" role="heading" aria-level="1">FoodDate</span>'}
let alertOwner='',alerts=[],alertRead=new Set(),alertRequest=0,alertLoaded=false;
const alertKey=a=>[a.kind,a.chat,a.event_time].join('/');
function alertText(a){
 if(a.kind==='like')return 'Someone liked you';
 if(a.kind==='message')return 'New message';
 return 'Your date is '+(a.kind==='hour'?'within an hour':'within 24 hours');
}
function rememberAlerts(){
 try{localStorage.setItem('fooddate-read-'+alertOwner,JSON.stringify([...alertRead].slice(-150)))}catch{}
}
let invitationCount=0,invitationRequest=0;
function chatEvents(id){
 const keys=alerts.filter(a=>a.chat===id&&a.kind==='message').map(alertKey);
 for(const d of plannedDates||[]){
  if(d.match_id===id&&d.proposer!==user.id&&d.status==='pending'&&Date.parse(d.meeting_at)>Date.now())keys.push('invite/'+id+'/'+d.id);
 }
 return keys;
}
function readChat(id){
 if(!id||alertOwner!==user?.id||document.hidden)return;
 for(const key of chatEvents(id))alertRead.add(key);
 rememberAlerts();
}
function updateChatDots(){
 for(const link of root.querySelectorAll('.conversation-list .chat-link')){
  const portrait=link.closest('.match-row').querySelector('.match-portrait');
  const unread=chatEvents(link.dataset.value).some(k=>!alertRead.has(k));
  const dot=portrait.querySelector('.invitation-badge');
  if(unread&&!dot)portrait.insertAdjacentHTML('beforeend','<span class="invitation-badge" aria-hidden="true"></span>');
  if(!unread)dot?.remove();
  if(unread)link.setAttribute('aria-description','New activity');
  else link.removeAttribute('aria-description');
 }
}
let likeDotRequest=0,likeDotOwner='',incomingIds=new Set();
function hasIncoming(){
 return likeDotOwner===user?.id&&incomingIds.size>0;
}
function setIncoming(people){
 likeDotRequest++;
 likeDotOwner=user?.id;
 const next=new Set(people.map(p=>p.id).filter(id=>!pendingDecisions.has(id)&&!matches.some(m=>m.person.id===id)));
 if(next.size!==incomingIds.size||[...next].some(id=>!incomingIds.has(id)))tabState.delete('likes');
 incomingIds=next;
 const tab=root.querySelector('.nav [data-value="likes"]');
 if(!tab)return;
 tab.setAttribute('aria-label',hasIncoming()?'Likes you, incoming likes':'Likes you');
 const dot=tab.querySelector('.invitation-badge');
 if(hasIncoming()&&!dot)tab.insertAdjacentHTML('beforeend',invitationBadge(true));
 if(!hasIncoming())dot?.remove();
}
async function refreshLikeDot(){
 const owner=user?.id,seq=++likeDotRequest;
 if(!owner)return;
 const data=await rpc('incoming_likes',{web_app:true}).catch(()=>null);
 if(seq===likeDotRequest&&owner===user?.id&&Array.isArray(data?.people))setIncoming(data.people);
}
function invitationBadge(show=invitationCount){
 return show?'<span class="invitation-badge" aria-hidden="true"></span>':'';
}
function signalInvites(dates){
 if(!dates||!user)return;
 const previousCount=invitationCount;
 invitationCount=dates.filter(d=>d.status==='pending'&&d.proposer!==user.id&&Date.parse(d.meeting_at)>Date.now()).length;
 const tab=root.querySelector('.nav [data-value="matches"]');
 if(tab&&previousCount!==invitationCount){tab.setAttribute('aria-label',invitationCount?'Matches, pending invitations':'Matches');tab.querySelector('.invitation-badge')?.remove();tab.insertAdjacentHTML('beforeend',invitationBadge())}
}
async function refreshInvites(){
 if(page==='matches')return;
 const owner=user.id,n=++invitationRequest;
 const dates=await upcomingDates().catch(()=>null);
 if(owner===user?.id&&n===invitationRequest&&page!=='matches')signalInvites(dates);
}
function clearAlerts(){
 likeDotRequest++;likeDotOwner='';incomingIds.clear();
 invitationCount=0;invitationRequest++;
 alertRequest++;alertOwner='';alerts=[];alertRead=new Set();alertLoaded=false;
}
async function refreshAlerts(includeLikes=true){
 if(!user||!profile||document.hidden)return;
 const owner=user.id;
 if(alertOwner!==owner){
  clearAlerts();alertOwner=owner;
  try{alertRead=new Set(JSON.parse(localStorage.getItem('fooddate-read-'+owner)||'[]'))}catch{}
 }
 void refreshInvites();
 if(includeLikes)void refreshLikeDot();
 const request=++alertRequest;
 try{
  const rows=await rpc('my_alerts');
  if(request!==alertRequest||user?.id!==owner||!Array.isArray(rows))return;
  const previous=new Set(alerts.map(alertKey));
  alerts=rows;
  if(page==='matches'&&currentMatch)readChat(currentMatch);
  updateChatDots();
  const fresh=alerts.find(a=>!previous.has(alertKey(a))&&!alertRead.has(alertKey(a)));
  if(fresh&&alertLoaded&&!editing&&!overlay.firstElementChild)toast(alertText(fresh));
  alertLoaded=true;rememberAlerts();return true;
 }catch{return false}
}
async function upcomingDates(){
 if(review)return review.plans.filter(d=>['accepted','pending'].includes(d.status)&&Date.parse(d.meeting_at)>Date.now()).map(d=>({...d}));
 const {data,error}=await db.from('meetups').select('id,match_id,meeting_at,meeting_place,status,proposer').in('status',['accepted','pending']).gt('meeting_at',new Date().toISOString()).order('meeting_at');
 return error?null:data;
}
let plannedDates=[],matchRequest=0;
const moreIcon=glyph('more');
const rowArrow=glyph('arrow','row-arrow');
function datesList(){
 if(plannedDates===null)return '<p class="muted">Couldn’t load upcoming dates. Retrying…</p>';
 const rows=[];
 for(const d of [...plannedDates].sort((a,b)=>Date.parse(a.meeting_at)-Date.parse(b.meeting_at))){
  const when=new Date(d.meeting_at),m=matches.find(x=>x.id===d.match_id);
  if(!m||d.status!=='accepted'||when.getTime()<=Date.now())continue;
  const time=when.toLocaleString([],{weekday:'short',hour:'2-digit',minute:'2-digit'});
  rows.push(`<button class="date-link" data-action="open-date" data-value="${E(m.id)}" data-invitation="${E(d.id)}">
   <time datetime="${E(d.meeting_at)}">${E(when.toLocaleString([],{month:'short'}))}<strong>${when.getDate()}</strong></time>
   <span class="details"><strong>${E(m.person.name)}</strong><small>${E(time)} · ${E(d.meeting_place)}</small></span>${rowArrow}</button>`);
 }
 return rows.length?`<section class="dates-list"><h2>Upcoming dates</h2>${rows.join('')}</section>`:'';
}
setInterval(()=>{if(user&&profile&&!document.hidden)refreshAlerts()},30000);
document.addEventListener('visibilitychange',()=>{if(!document.hidden)refreshAlerts()});
function headerAction(){
 if(page==='settings')return walletPill();
 if(page==='profile')return `<button type="button" class="settings-wheel" data-action="settings" aria-label="Settings" title="Settings">${icon('settings')}</button>${walletPill()}`;
 if(page!=='discover')return walletPill();
 const count=activeFilters(discoverFilters());
 return `<button class="location-filter" aria-label="Discover filters${count?', '+count+' active':''}" data-active="${!!count}" data-action="location">${icon('filters')}</button>${walletPill()}`;
}
let settingsOrigin='profile',editOrigin='settings';
function tabTitle(){
 const label={discover:'Discover',profile:'You',likes:'Likes you',matches:'Matches'}[page];
 if(!label)return logo();
 const total=page==='matches'?matches.length:page==='likes'?incomingTotal:null;
 return `<span class="logo wordmark tab-title" role="heading" aria-level="1">${label}${total===null?'':'<span class="likes-count">'+total+'</span>'}</span>`;
}
function top(setup=false){const active=page==='settings'?settingsOrigin:page;return `<header class="top">${page==='likes'&&candidateIndex>=0?'<div class="likes-header"><button class="thread-back" data-action="back-likes" aria-label="Back to Likes">'+rowArrow+'</button><strong>Likes you</strong></div>':tabTitle()}${setup?'':`<nav class="nav" aria-label="Main navigation">${['discover','likes','matches','profile'].map(n=>`<button aria-current="${active===n?'page':'false'}" class="${active===n?'active':''} ${n==='profile'&&canClaim()?'gift-ready':''}"  data-action="nav" data-value="${n}" aria-label="${n==='likes'&&hasIncoming()?'Likes you, incoming likes':n==='profile'&&canClaim()?'Profile, gift available':n==='matches'&&invitationCount?'Matches, pending invitations':n[0].toUpperCase()+n.slice(1)}"><span class="nav-content">${n==="likes"?heartIcon():icon(n)}</span>${n==='matches'?invitationBadge():n==='likes'?invitationBadge(hasIncoming()):''}</button>`).join('')}</nav><div class="header-actions">${headerAction()}</div>`}</header>`}
function entryHeader(action,title,stepLabel=''){
 return `<button type="button" class="entry-back" data-action="${action}" aria-label="Back">${rowArrow}</button><h1>${title}</h1>${stepLabel}`;
}
function entryBrand(){return `<div class="entry-brand">${brandMark()}FoodDate</div>`}
function renderPhilosophy(){
 root.innerHTML=`<main class="entry philosophy">
 <header class="entry-head"><h1>Philosophy</h1>${brandMark()}</header><section>
 <p>Food brings people together. We sit down with friends to catch up, cook for the people we love and share a meal when we have something to celebrate.</p>
 <p>We think it’s a lovely way to meet someone new, too. You pick a place, order something you like and spend a little time together.</p>
 <p>Maybe you split a pizza or share a slice of cake. Somewhere along the way, you start laughing, swapping stories and getting to know each other.</p>
 <p>We believe a great first date can be as simple as sharing a meal.</p>
 <p>If you agree, FoodDate is for you.</p></section>
 <div class="step-buttons"><button type="button" class="btn secondary" data-action="welcome">Back</button><button type="button" class="btn" data-action="agree-philosophy">Agree</button></div>
 </main>`;
 window.scrollTo(0,0);
}
function renderAuth(){
 releaseLoginSize();loginViewport=null;
 root.innerHTML=`<main class="entry welcome">
 <section class="welcome-hero">${entryBrand()}</section>
 <div id="notice" class="notice" role="alert"></div>
 <div class="welcome-actions step-buttons">
 <button type="button" class="btn secondary full" data-action="start-signup">I’m new</button>
 <button type="button" class="btn full" data-action="open-login">Log in</button>
 </div></main>`;
}
function renderLogin(){releaseLoginSize();loginViewport=null;root.innerHTML=`<main class="entry"><header class="entry-head"><h1>Log in</h1></header><div class="login-content"><form id="auth-form"><div class="field"><label for="email">Email address</label><input id="email" autocapitalize="none" spellcheck="false" name="email" type="email" autocomplete="email" placeholder="you@example.com" required></div><div class="field"><label for="password">Password</label><div class="password-wrap"><input id="password" name="password" type="password" autocomplete="current-password" placeholder="Enter your password" required><button type="button" data-action="reveal" aria-controls="password" aria-label="Show password" aria-pressed="false">Show</button></div></div><div id="notice" class="notice" role="alert"></div><div class="step-buttons"><button type="button" class="btn secondary" data-action="welcome">Back</button><button class="btn" type="submit" aria-live="polite">Log in</button></div></form><button type="button" class="auth-help" data-action="forgot-password">Forgot password?</button><!--mobile-notice--><footer>${legalLinks()}</footer></div></main>`;sizeSignup();measureLogin()}
function yearsOld(value,today=new Date().toISOString().slice(0,10)){
 if(!/^\d{4}-\d{2}-\d{2}$/.test(value||''))return null;
 const date=new Date(value+'T00:00:00Z');
 if(!Number.isFinite(date.getTime())||date.toISOString().slice(0,10)!==value)return null;
 return Number(today.slice(0,4))-Number(value.slice(0,4))-(today.slice(5)<value.slice(5)?1:0);
}
function validBirthdate(value){const age=yearsOld(value);return age!==null&&age>=18&&age<=120}
function birthLimit(years,offset=0){
 const now=new Date(),year=now.getUTCFullYear()-years,month=now.getUTCMonth();
 const day=Math.min(now.getUTCDate(),new Date(Date.UTC(year,month+1,0)).getUTCDate());
 return new Date(Date.UTC(year,month,day+offset)).toISOString().slice(0,10);
}
function birthHint(value){
 if(!value)return 'Only your age is shown on your profile.';
 return validBirthdate(value)?'Age '+yearsOld(value)+' · Your birthdate stays private.':'Enter a valid birthdate for ages 18 to 120.';
}
function setDraft(k,v){if(k==='birthdate')document.getElementById('age-hint').textContent=birthHint(v);if(k==='favoriteFood'){draft.likes=v.trim()?[v]:[];}else if(k==='dislikedFood'){draft.dislikes=v.trim()?[v]:[];}else draft[k]=v}
function setupField(k,label,type='text',extra=''){return `<div class="field"><label for="${k}">${label}</label><input id="${k}" data-field="${k}" type="${type}" value="${E(draft[k])}" ${extra}></div>`}
function choice(k,opts){return `<div class="choice" role="group" aria-label="${E(k)}">${Object.entries(opts).map(([v,l])=>`<button type="button" data-action="choice" data-field="${k}" data-value="${v}" aria-pressed="${draft[k]===v}" class="${draft[k]===v?'selected':''}">${E(l)}</button>`).join('')}</div>`}
const cityLists=new Map();
const searchName=s=>s.normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase().replace(/ø/g,'o').replace(/ł/g,'l').replace(/ß/g,'ss').trim();
function locationField(id){
 const country=id==='country';
 return `<div class="field city-field">
 <label for="${id}">${country?'Country':'Which city are you closest to?'}</label>
 <div class="city-picker">
 <input id="${id}" type="text" role="combobox" aria-autocomplete="list" aria-controls="${id}-list" aria-expanded="false" aria-describedby="${id}-note" autocomplete="off" autocorrect="off" spellcheck="false" maxlength="80" required value="${E(draft[id]||'')}">
 <div id="${id}-list" role="listbox" aria-label="${country?'Countries':'Cities'}" hidden></div></div>
 <small class="muted" id="${id}-note" role="status"></small></div>`;
}
function bindLocations(model=draft){
 const city=bindPicker('city',model);
 bindPicker('country',model,()=>{model.city='';root.querySelector('#city').value='';city()});
}
function bindPicker(id,model,onChange){
 const country=id==='country',input=root.querySelector('#'+id),list=root.querySelector('#'+id+'-list'),note=root.querySelector('#'+id+'-note');
 let options=[],shown=[],active=-1,ready=false,request=0;
 function close(){
  list.hidden=true;active=-1;
  input.setAttribute('aria-expanded','false');input.removeAttribute('aria-activedescendant');
 }
 function highlight(i){
  if(!shown.length)return;
  active=(i+shown.length)%shown.length;
  list.querySelector('[aria-selected=true]')?.setAttribute('aria-selected','false');
  list.children[active].setAttribute('aria-selected','true');
  const item=list.children[active];input.setAttribute('aria-activedescendant',item.id);
  item.scrollIntoView({block:'nearest'});
 }
 function choose(i){
  if(!shown[i])return;
  const changed=model[id]!==shown[i].name;
  model[id]=input.value=shown[i].name;
  if(changed)onChange?.();
  close();note.textContent='';input.blur();
 }
 function suggest(){
  close();if(!ready)return;
  const q=searchName(input.value);
  const matches=q?options.filter(o=>o.key.includes(q)):options;
  shown=q?matches.filter(o=>o.key.startsWith(q)).concat(matches.filter(o=>!o.key.startsWith(q))):options;
  list.innerHTML=shown.map((o,i)=>`<div role="option" id="${id}-option-${i}" data-index="${i}" aria-selected="false">${E(o.name)}</div>`).join('');
  note.textContent=!shown.length?(country?'No matching country.':'No results. Try a nearby city.'):'';
  if(shown.length){list.hidden=false;list.scrollTop=0;input.setAttribute('aria-expanded','true')}
 }
 async function load(){
  if(country){
   input.placeholder='Search for a country';
   options=countries.map(name=>({name,key:searchName(name)})).sort((a,b)=>a.key.localeCompare(b.key));
   ready=true;return;
  }
  const region=model.country,token=++request;
  close();ready=false;options=[];input.disabled=!region;
  input.placeholder=region?'Search for a city':'Select a country first';
  note.textContent=region?'Loading cities…':'';
  if(!region)return;
  try{
   if(!cityLists.has(region)){
    const names=await rpc('city_options',{region});
    if(!Array.isArray(names)||!names.length)throw Error();
    cityLists.set(region,names.map(name=>({name,key:searchName(name)})).sort((a,b)=>a.key.localeCompare(b.key)));
   }
   if(token!==request||!input.isConnected)return;
   options=cityLists.get(region);ready=true;note.textContent='';
   if(document.activeElement===input)suggest();
  }catch{
   if(token!==request||!input.isConnected)return;
   note.innerHTML='Couldn’t load cities. <button type="button" class="city-retry">Try again</button>';
   note.querySelector('button').onclick=load;
  }
 }
 input.oninput=()=>{
  if(model[id]){model[id]='';onChange?.()}
  suggest();
 };
 input.onfocus=()=>{if(model[id])input.select();suggest()};
 input.onclick=suggest;
 input.onblur=()=>{close();if(ready)note.textContent=input.value&&!model[id]?'Select a '+id+' from the list.':''};
 input.onkeydown=e=>{
  if(e.isComposing)return;
  if(e.key==='Escape'){close();return}
  if(e.key==='ArrowDown'||e.key==='ArrowUp'){
   e.preventDefault();if(list.hidden)suggest();
   if(!list.hidden)highlight(e.key==='ArrowDown'?active+1:active<0?shown.length-1:active-1);
  }else if(e.key==='Enter'&&!list.hidden){e.preventDefault();choose(active<0?0:active)}
 };
 list.onmousedown=e=>e.preventDefault();
 list.onclick=e=>{const option=e.target.closest('[role=option]');if(option)choose(+option.dataset.index)};
 load();return load;
}
function setupBreak(id,title){
 return editing?'':`</section><section class="setup-section" aria-labelledby="setup-${id}"><h2 id="setup-${id}">${title}</h2>`;
}
function renderSetup(){const scroll=root.querySelector('.profile-editor')?.scrollTop||0;root.innerHTML=`${editing?`<header class="conversation-head settings-head edit-head"><button type="button" class="thread-back" data-action="cancel-edit" aria-label="Back to settings">${rowArrow}</button><h1>Edit profile</h1></header><main class="setup single-setup profile-editor">`:`<main class="setup single-setup signup-flow"><div class="setup-header entry-head">${entryHeader('exit-setup','Create your profile')}</div>`}<form id="setup-form" novalidate>${signupOpen&&!user?`<section class="setup-section" aria-labelledby="setup-account"><h2 id="setup-account">Account</h2><div class="field"><label for="signup-email">Email address</label><input id="signup-email" autocapitalize="none" spellcheck="false" data-credential="email" type="email" autocomplete="email" value="${E(credentials.email)}" placeholder="Email address" required></div><div class="field"><label for="signup-password">Password</label><div class="password-wrap"><input id="signup-password" data-credential="password" type="password" autocomplete="new-password" minlength="8" placeholder="At least 8 characters" required><button type="button" data-action="reveal" aria-controls="signup-password" aria-label="Show password" aria-pressed="false">Show</button></div></div></section>`:''}<section class="setup-section" aria-labelledby="setup-photos"><h2 id="setup-photos">Photos</h2>${editing?'':'<div class="field-label">Add 3 profile photos</div>'}<div class="photos">${[0,1,2].map(i=>`<div class="photo-slot" ${draft.photos[i]?'':'data-action="photo"'} data-index="${i}" ${draft.photos[i]?'':'role="button" tabindex="0"'}>${draft.photos[i]?`<img data-await-photo decoding="async" src="${imgURL(draft.photos[i])}" alt="Profile photo ${i+1}"><button type="button" class="replace-photo" data-action="photo" data-index="${i}" aria-label="Replace photo ${i+1}">${glyph('edit')}</button>`:'<span class="plus">+</span><span>Add photo</span>'}</div>`).join('')}</div><input id="photo-input" type="file" accept="image/*" hidden></section><section class="setup-section" aria-labelledby="setup-about"><h2 id="setup-about">About you</h2>${setupField('name','First name','text','maxlength="40" autocomplete="given-name"')}<div class="field"><label for="birthdate">Date of birth</label><input id="birthdate" type="date" autocomplete="bday" data-field="birthdate" min="${birthLimit(121,1)}" max="${birthLimit(18)}" value="${E(draft.birthdate||'')}" aria-describedby="age-hint" required><small class="muted" id="age-hint" aria-live="polite">${birthHint(draft.birthdate)}</small></div>${editing?'<div class="field-label">Gender</div>':setupBreak('gender','Gender')}${choice('gender',Object.fromEntries(Object.entries(genderLabels).filter(([k])=>k!=='all')))}</section><section class="setup-section" aria-labelledby="setup-food"><h2 id="setup-food">Food &amp; drink</h2><div class="field"><label for="favorite-food">What is your favourite food?</label><textarea id="favorite-food" data-field="favoriteFood" class="food-textarea" maxlength="1000" placeholder="I love homemade pasta, sushi and a good coffee…" rows="4">${E((draft.likes||[]).join(', '))}</textarea></div><div class="field"><label for="disliked-food">What food do you not like at all?</label><textarea id="disliked-food" data-field="dislikedFood" class="food-textarea" maxlength="1000" placeholder="Seafood, mushrooms, olives…" rows="4">${E((draft.dislikes||[]).join(', '))}</textarea></div></section><section class="setup-section" aria-labelledby="setup-dating"><h2 id="setup-dating">${editing?'Dating preferences':'Location'}</h2>${locationField('country')}${locationField('city')}${setupBreak('pay','The bill')}<div class="field-label">Who should pay for the date?</div>${choice('pay',payLabels)}${setupBreak('want','Dating preferences')}<div class="field-label">Who would you like to date?</div>${choice('want',genderLabels)}</section>${signupOpen&&!user?`<section class="setup-section" aria-labelledby="setup-confirm"><h2 id="setup-confirm">Almost there</h2><div class="consent"><input id="signup-consent" type="checkbox" data-credential="consent" aria-labelledby="signup-consent-text" ${credentials.consent?'checked':''} required><span id="signup-consent-text"><label for="signup-consent">I am 18 or older and agree to the</label> <button type="button" class="safety-link" data-action="legal" data-value="terms">terms</button> <label for="signup-consent">and acknowledge the</label> <button type="button" class="safety-link" data-action="legal" data-value="privacy">privacy policy</button>.</span></div></section>`:''}<div id="notice" class="notice" role="alert"></div><button type="submit" class="btn full setup-submit">${editing?'Save changes':signupOpen&&!user?'Create account':'Start discovering'}</button></form></main>`;if(!editing){
 const form=root.querySelector('#setup-form');
 // Keep the signup order consistent with validation, including after a photo update.
 form.querySelector('#setup-food').parentElement.before(form.querySelector('#setup-photos').parentElement);
 form.querySelectorAll('textarea').forEach(input=>input.rows=2);
 form.addEventListener('input',()=>error(''));
 form.querySelectorAll('.setup-section input').forEach(input=>{
  if(!['text','password','email'].includes(input.type)||input.role==='combobox')return;
  input.enterKeyHint='next';
  input.addEventListener('keydown',e=>{
   if(e.key!=='Enter'||e.isComposing)return;
   const fields=[...input.closest('.setup-section').querySelectorAll('input')];
   const next=fields[fields.indexOf(input)+1];
   if(next){e.preventDefault();input.blur();next.focus({preventScroll:true})}
  });
 });
}
bindLocations();syncSignupPage();const pass=root.querySelector('#signup-password');if(pass)pass.value=credentials.password;if(scroll&&editing)root.querySelector('.profile-editor').scrollTop=scroll}
function validateSetup(){if(signupOpen&&!user){const email=document.getElementById('signup-email');credentials.email=email.value;credentials.password=document.getElementById('signup-password').value;if(!credentials.email.trim()||!email?.validity.valid)return ['Enter a valid email address.','#signup-email'];if(credentials.password.length<8)return ['Choose a password with at least 8 characters.','#signup-password'];}if(draft.name.trim().length>40)return ['Use up to 40 characters for your name.','#name'];if(!draft.name.trim())return ['Enter your first name.','#name'];if(!validBirthdate(draft.birthdate))return ['Enter a valid birthdate. You must be 18 to 120 years old.','#birthdate'];if(!draft.gender)return ['Choose your gender.','[data-field="gender"]'];if(draft.photos.length!==3)return ['Add all 3 profile photos.','.photo-slot[data-action]'];if(!(draft.likes||[]).some(x=>x.trim()))return ['Tell us what you like to eat or drink.','#favorite-food'];if(draft.likes.join(', ').trim()===draft.dislikes.join(', ').trim())return ['Choose different foods for likes and dislikes.','#favorite-food'];if(!countries.includes(draft.country)||document.getElementById('country').value!==draft.country)return ['Select a country from the list.','#country'];if(draft.city.trim().length>80)return ['Use up to 80 characters for your city.','#city'];if(!draft.city.trim())return ['Select a city from the dropdown.','#city'];if(!draft.pay)return ['Choose your payment preference.','[data-field="pay"]'];if(!draft.want)return ['Choose who you would like to date.','[data-field="want"]'];if(signupOpen&&!user&&!credentials.consent)return ['Confirm your age and acknowledge the terms and privacy policy.','#signup-consent'];return null}
function setupError(msg,selector){error(msg);toast(msg);const field=document.querySelector(selector);if(field){
 if(editing)field.scrollIntoView({block:'center'});
 else if(document.activeElement!==field)document.activeElement?.blur();
 field.focus({preventScroll:true});
}}
const nativeApp=document.documentElement.classList.contains('native-app');
let manageDoubleFor=null,quota=null,checkoutReady=false,checkingOut=false;
// The original web_app flag enables the server-verified account pass on every platform.
let quotaRequest=0;
async function fetchQuota(keepOnFailure=false){
 const request=++quotaRequest;
 const member=user?.id;
 if(!member)return;
 const result=await rpc('heart_status').catch(()=>null);
 if(request===quotaRequest&&user?.id===member&&(result||!keepOnFailure)){
  quota=result;syncWallet();
 }
}
const hasPlus=()=>!!quota?.expires&&Date.parse(quota.expires)>Date.now();
const leftToday=()=>hasPlus()||quota?.unlimited_likes===true?Infinity:Math.max(0,quota?.balance||0);
const canClaim=()=>!!quota&&(quota.claimable||Date.parse(quota.reset)<=Date.now());
const giftIcon=()=>glyph('gift','gift-icon');
function giftRemaining(){
 const ms=Date.parse(quota?.reset)-Date.now();
 if(!(ms>0))return '';
 return ms>=3600000?Math.ceil(ms/3600000)+'h':Math.ceil(ms/60000)+'m';
}
function giftText(){
 if(canClaim())return 'Claim '+(quota?.gift||5)+' likes';
 const left=giftRemaining();
 return left?'Next gift in '+left:'Gift';
}
let claimingGift=false;
function refreshGift(){
 const claim=root.querySelector('.deck-actions .claim');
 if(claim){
  const ready=canClaim();
  claim.disabled=claimingGift||!ready;
  claim.setAttribute('aria-label',giftText());
  const time=claim.querySelector('.gift-time');
  const left=giftRemaining();
  time.innerHTML=!ready&&left?'Next '+giftIcon()+' in '+left:'';
 }
 const tab=root.querySelector('.nav [data-value=profile]');
 if(tab){
  tab.classList.toggle('gift-ready',!!canClaim());
  tab.setAttribute('aria-label',canClaim()?'Profile, gift available':'Profile');
 }

}
setInterval(refreshGift,30000);
document.addEventListener('visibilitychange',()=>{if(!document.hidden)refreshGift()});
function flyGift(rect){
 const el=document.createElement('div');el.className='gift-flight';el.innerHTML=heartIcon();
 const target=root.querySelector('.wallet-heart')?.getBoundingClientRect();
 const x=rect.left+rect.width/2,y=rect.top+rect.height/2;
 el.style.left=x-21+'px';el.style.top=y-21+'px';document.body.append(el);
 el.animate(reduceMotion()?[{opacity:1},{opacity:0}]:[{transform:'scale(.6)'},{transform:'translateY(-46px) scale(1.15)',offset:.38},{transform:'translate('+((target?target.left+target.width/2:x)-x)+'px,'+((target?target.top+target.height/2:y-90)-y)+'px) scale(.5)',opacity:0}],{duration:680,easing:'ease-out'}).onfinish=()=>el.remove();
}
const claimLabel=()=> '';
const walletText=()=>!quota?'':leftToday()===Infinity?'∞':String(leftToday());
async function claimDaily(button){
 if(claimingGift||!canClaim())return;
 claimingGift=true;
 const owner=user.id;
 button??=root.querySelector('.claim');const rect=button?.getBoundingClientRect();if(button)button.disabled=true;
 try{const result=await rpc('claim_hearts');if(owner===user?.id){quotaRequest++;quota=result;syncWallet();if(result.awarded&&rect)for(let i=0;i<(result.amount||1);i++)setTimeout(()=>flyGift(rect),i*105)}}
 catch{toast('Could not claim reward. Try again.')}
 finally{claimingGift=false;refreshGift()}
}
function walletPill(){return `<button class="wallet" data-action="premium" aria-label="Like balance and shop"><span class="wallet-heart">${icon('heart')}</span><span class="wallet-count" aria-live="polite">${walletText()}</span></button>`}
let resetTimer;
function syncWallet(){refreshGift();
 const settingsBalance=root.querySelector('.settings-shop-balance');
 if(settingsBalance)settingsBalance.innerHTML=icon('heart')+walletText();
 const count=root.querySelector('.wallet-count');if(count)count.textContent=walletText();

 clearTimeout(resetTimer);
 const remaining=Date.parse(quota?.reset)-Date.now();
 if(remaining>0&&remaining<90000000)resetTimer=setTimeout(()=>fetchQuota(true),remaining+500);
}
const previewPlans=[['35','2.90'],['70','4.90'],['140','8.90']];
let chosenPlan=0,storePrices={},storeBusy=false,recoveringPurchases=false;
const appleClient=nativeApp&&document.documentElement.dataset.platform==='iOS';
const storeSKU=i=>'fooddate_hearts_'+previewPlans[i][0];
let playReady=false;
async function playCall(sku){
 if(!androidClient||!user||review)return false;
 const owner=user.id;
 const digest=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(owner));
 const account=Array.from(new Uint8Array(digest),v=>v.toString(16).padStart(2,'0')).join('');
 if(owner!==user?.id)return false;
 return window.flutter_inappwebview.callHandler('fooddatePlay',sku,account);
}
async function startPlay(button){
 const sku=storeSKU(chosenPlan);
 if(storeBusy||!playReady||!storePrices[sku]||hasPlus()||review)return;
 storeBusy=true;button.disabled=true;
 try{if(!await playCall(sku))throw Error()}
 catch{storeBusy=false;button.disabled=false;toast('Google Play is unavailable. Please try again.')}
}
window.playResult=async(status,sku,purchase)=>{
 if(!androidClient||!user||review)return;
 const owner=user.id;
 try{
  if(status==='pending')return toast('Waiting for Google Play approval.');
  if(status==='canceled')return;
  if(!['purchased','restored'].includes(status))return toast('Purchase interrupted.');
  const {data,error}=await db.functions.invoke('google-pass',{body:{sku,purchase}});
  if(error||!data?.ok)throw Error();
  if(owner!==user?.id)return;
  await fetchQuota();
  if(owner!==user?.id)return;
  tabState.delete('likes');
  if(overlay.querySelector('.plus-content'))closeDialog();
  if(page==='likes')await navigate('likes');
  if(page==='settings')renderSettings();
  toast('Purchase confirmed.');
 }catch{if(owner===user?.id)toast('Couldn’t verify your purchase. Reopen Shop to retry.')}
 finally{storeBusy=false;const b=overlay.querySelector('[data-action=google-pass]');if(b)b.disabled=!playReady||!storePrices[storeSKU(chosenPlan)]}
};
async function applePass(action,button,subscription=null){
 if(!appleClient||!user||storeBusy||!profile)return;
 const owner=user.id,sku=subscription||storeSKU(chosenPlan);
 if(action==='buy'&&(!storePrices[sku]||hasPlus()||(subscription&&Date.parse(quota?.double_until)>Date.now())))return;
 const args={owner:review?owner.replace(/^review-/, ''):owner,review:review?'yes':'no',sku};
 const call=(method,data)=>window.flutter_inappwebview.callHandler('fooddateStore',method,data);
 storeBusy=true;recoveringPurchases=action==='recover';
 if(button)button.disabled=true;
 try{
  const result=await call(action,args);
  if(owner!==user?.id)return;
  if(action==='redeem'){
   if(result==='closed')syncOfferPending=true;
   else toast(result==='unsupported'?'Offer codes require iOS 16.3 or later.':'Could not open the App Store.');
   return;
  }
  if(action==='restore'&&!result)return toast('No gift pass found.');
  if(!result||result==='cancelled')return;
  if(result==='sandbox')return toast('This purchase requires TestFlight or the Apple sandbox.');
  if(result==='pending')return toast('Apple is waiting for purchase approval.');
  if(!result.jws)return toast('App Store purchase unavailable. Check your connection and try again.');
  if(owner!==user?.id)return;
  if(review){
   if(!result.sandbox||!result.id)throw Error();
   if(/^fooddate_gift_[123]_[234]$/.test(result.sku)){
    const receipts=JSON.parse(localStorage.getItem('reviewGifts:'+owner)||'{}');
    receipts[result.sku]=!result.revoked;
    localStorage.setItem('reviewGifts:'+owner,JSON.stringify(receipts));
    review.factor=1;
    for(const key of Object.keys(receipts).sort())if(receipts[key]&&Number(key.at(-3))<=review.factor)review.factor=Math.max(review.factor,Number(key.at(-1)));
   }else if([doubleSKU,annualSKU,"fooddate_double_likes_month","fooddate_double_likes_year"].includes(result.sku))review.doubleUntil=result.expiration;
   else review.creditApple(result.id,result.sku);
  }else if(result.sandbox){
   await call('finish',{...args,id:result.id});
   if(button?.isConnected)toast('Test purchase complete. Use review mode for test likes.');
   return;
  }
  else{
   const {data,error}=await db.functions.invoke('apple-pass',{body:{jws:result.jws}});
   if(error||!data?.ok)throw Error();
  }
  await call('finish',{...args,id:result.id});
  if(owner!==user?.id)return;
  await fetchQuota();
  if(owner!==user?.id)return;
  if(result.sku.startsWith('fooddate_gift_')||[doubleSKU,annualSKU,"fooddate_double_likes_month","fooddate_double_likes_year"].includes(result.sku)){
   if(overlay.querySelector('#reward-history'))await showRewards();

   const panel=overlay.querySelector('.plus-content');
   if(panel&&!panel.querySelector('.waiting-prices'))panel.innerHTML=planCard();
   if(action==='restore')toast(quota?.gift>5?'Gift multiplier restored.':'No active gift pass found.');
   return;
  }
  tabState.delete('likes');
  if(overlay.querySelector('.plus-content'))closeDialog();
  if(page==='likes')await navigate('likes');
  if(page==='settings')renderSettings();
  toast('Purchase confirmed.');
 }catch{if(['restore','buy'].includes(action))toast('Couldn’t confirm this purchase. Reopen Shop to retry verification.')}
 finally{storeBusy=false;recoveringPurchases=false;if(button)button.disabled=false;const shopPanel=overlay.querySelector('.plus-content');if(shopPanel&&!shopPanel.querySelector('.waiting-prices')&&shopPanel.querySelector('.heart-shop'))shopPanel.innerHTML=planCard();if(syncOfferPending){syncOfferPending=false;queueMicrotask(window.syncAppleOffer)}}
}
function priceLabel(i){
 const [term,amount]=previewPlans[i];
 return nativeApp?storePrices[storeSKU(i)]||'Unavailable':'CHF '+amount;
}
let catalogRequest=0;
async function loadStorePrices(){
 if(!nativeApp)return;
 const request=++catalogRequest;
 try{
  const prices=await Promise.race([
   window.flutter_inappwebview.callHandler('fooddateCatalog'),
   new Promise(resolve=>setTimeout(()=>resolve({}),2500))
  ])||{};
  if(request===catalogRequest)storePrices=prices||{};
 }catch{if(request===catalogRequest)storePrices={}}
}
function selectPlan(i){
 if((storeBusy&&!recoveringPurchases)||checkingOut||!previewPlans[i])return;
 chosenPlan=i;
 const shop=overlay.querySelector('.heart-shop');
 if(!shop)return;
 for(const pack of shop.querySelectorAll('[data-action=plan-term]')){
  pack.setAttribute('aria-pressed',String(Number(pack.dataset.value)===i));
 }
 const buy=shop.querySelector('button.btn.full');
 const option=document.createElement('template');
 option.innerHTML=planCard();
 const next=option.content.querySelector('button.btn.full');
 buy.disabled=next.disabled;
 buy.replaceChildren(...next.childNodes);
 if(next.hasAttribute('aria-label'))buy.setAttribute('aria-label',next.getAttribute('aria-label'));
 else buy.removeAttribute('aria-label');
}
function planCard(){
 const options=previewPlans.map(([amount],i)=>`<button type="button" data-action="plan-term" data-value="${i}" aria-pressed="${chosenPlan===i}"><span class="pack-count">${icon('heart')}${amount}</span><strong>${E(priceLabel(i))}</strong></button>`).join('');
 const available=!storeBusy&&!checkingOut&&quota&&(!review||appleClient)&&(nativeApp?storePrices[storeSKU(chosenPlan)]&&(appleClient||playReady):checkoutReady);
 const action=appleClient?'apple-pass':nativeApp?'google-pass':'buy-premium';
 return `<section class="pass-card heart-shop"><h3>Likes</h3><div class="plan-options" role="group" aria-label="Like packs">${options}</div>
 <button class="btn full shop-action" data-action="${action}" ${available?`aria-label="Buy ${previewPlans[chosenPlan][0]} likes for ${E(priceLabel(chosenPlan))}"`:'disabled'}>${available?`<span>Buy</span><span class="buy-count">${icon('heart')}${previewPlans[chosenPlan][0]}</span><span>for ${E(priceLabel(chosenPlan))}</span>`:review&&!nativeApp?'Sign in to buy likes':review&&androidClient?'Preview only':'Purchases unavailable'}</button></section>${doublePanel()}`;
}
async function checkCheckout(){
 if(review){checkoutReady=false;return}
 checkoutReady=false;
 if(nativeApp||!user||hasPlus()||profile?.moderation_status!=='approved')return;
 const member=user.id;
 const {data,error}=await db.functions.invoke('premium',{body:{action:'availability'}});
 if(member===user?.id){
 checkoutReady=!error&&data?.heartPacks===true;
 manageDoubleFor=!error&&data?.manageDouble?member:null;
 }
}
let premiumRequest=0;
document.addEventListener('visibilitychange',async()=>{
 if(document.hidden||!appleClient||storeBusy||!overlay.querySelector('.heart-shop')||overlay.querySelector('.waiting-prices'))return;
 const panel=overlay.querySelector('.plus-content'),request=premiumRequest;
 if(!panel)return;
 await loadStorePrices();
 if(panel.isConnected&&request===premiumRequest&&!storeBusy)panel.innerHTML=planCard();
});
async function openPremium(limitReached=false){
 if(!user||!profile)return;
 dialog(premiumPanel(nativeApp?`<div class="waiting-prices" role="status" aria-label="Loading prices">${planCard()}</div>`:planCard()));
 const owner=user.id,origin=page,request=++premiumRequest,screen=root.firstElementChild;
 const current=()=>owner===user?.id&&origin===page&&request===premiumRequest&&root.firstElementChild===screen;
 if(nativeApp&&!hasPlus()){
  const prices=loadStorePrices();
  if(appleClient)await applePass('recover')
  if(androidClient){
   playReady=false;
   if(!review)try{
    const result=await db.functions.invoke('google-pass',{body:{action:'availability'}});
    playReady=!!result.data?.ok;
    if(playReady)void playCall('recover').catch(()=>{});
   }catch{}
  }
  if(!current())return;
  await prices;
  if(!current())return;
 }
 if(!quota&&review)await fetchQuota();
 if(!review){
  if(!quota||quota.expires&&!hasPlus())await fetchQuota();
  if(!current())return;

  if(quota&&!nativeApp&&!hasPlus())await checkCheckout().catch(()=>{});
 }
 if(!current())return;
 if(!quota){const panel=overlay.querySelector('.plus-content');if(panel)panel.textContent='Couldn’t load the shop. Please try again.';return}
 const panel=overlay.querySelector('.plus-content');
 if(panel)panel.innerHTML=planCard();
}
function premiumPanel(content){
 return `<div class="plus-top"><strong>Shop</strong><button type="button" aria-label="Close shop" class="close-icon" data-action="close-dialog">${icon('x')}</button></div><div class="plus-content">${content}</div>`;
}
async function buyPremium(button){
 if(review||nativeApp||checkingOut||!checkoutReady||!quota||hasPlus())return;
 checkingOut=true;button.disabled=true;
 try{
  const {data,error}=await db.functions.invoke('premium',{body:{action:'checkout',hearts:Number(previewPlans[chosenPlan][0])}});
  if(error||!data?.url||new URL(data.url).origin!=='https://checkout.stripe.com')throw Error('Couldn’t open checkout. Please try again.');
  location.assign(data.url);
 }finally{checkingOut=false;button.disabled=false}
}
async function handleReturn(){
 if(nativeApp||!user)return;
 const query=new URLSearchParams(location.search),state=query.get('premium');
 if(!['success','cancel'].includes(state))return;
 const session=query.get('session_id');
 history.replaceState(null,'',location.pathname);
 if(state==='cancel'){
   const attempt=query.get('attempt');
   if(attempt)await db.functions.invoke('premium',{body:{action:'expire',attempt}});
   return;
 }
 if(!/^cs_live_[a-zA-Z0-9]+$/.test(session||''))return;
 const {data,error}=await db.functions.invoke('premium',{body:{action:'verify',session}});
 await fetchQuota();render();
 toast(!error&&data?.paid?'Purchase confirmed.':'Payment not verified yet. Check Likes before retrying.');
}
let incomingTotal=0,likesExpiry=0,viewRequest=0;
function presence(p){
 if(!p?.seen_minute)return '';
 return '<span class="presence" data-online="'+(seenLabel(p.seen_minute)==='Online now')+'" data-seen="'+Number(p.seen_minute)+'">'+seenLabel(p.seen_minute)+'</span>';
}
function seenLabel(t){
 const minutes=Math.max(0,Math.floor(Date.now()/60000)-t);
 return minutes<3?'Online now':minutes<60?'Last seen '+minutes+' min ago':minutes<1440?'Last seen '+Math.floor(minutes/60)+' h ago':minutes<10080?'Last seen '+Math.floor(minutes/1440)+' d ago':'Last seen over a week ago';
}
function heartbeat(){
 if(!user||!profile||document.hidden)return;
 rpc('touch_presence').catch(()=>{});
 document.querySelectorAll('[data-seen]').forEach(el=>{el.textContent=seenLabel(+el.dataset.seen);el.dataset.online=String(el.textContent==='Online now')});
 if(page==='likes'&&!editing&&likesExpiry&&likesExpiry<=Date.now()){candidates=[];likesExpiry=0;renderDiscover()}
}
setInterval(heartbeat,60000);
document.addEventListener('visibilitychange',heartbeat);
function locationKey(){return 'fooddate-location-'+user.id}
const radii=[5,10,15,20,25,30,40,50,60,75,100,125,150,200,250,300,null];
const filterDefaults={radius_km:null,min_age:null,max_age:null,payment:'any'};
const localFilters=new Map();
function discoverFilters(){
 const f={...filterDefaults},key=locationKey();
 let saved=localFilters.get(key);
 if(!saved)try{saved=JSON.parse(localStorage.getItem(key))}catch{}
 if(!saved)return f;
 if(radii.includes(saved.radius_km))f.radius_km=saved.radius_km;
 for(const k of ['min_age','max_age'])if(Number.isInteger(saved[k])&&saved[k]>=18&&saved[k]<=99)f[k]=saved[k];
 if(f.min_age===18)f.min_age=null;
 return f;
}
function activeFilters(f){
 return [f.radius_km,f.min_age||f.max_age].filter(Boolean).length;
}
function selectedAges(form){
 const low=form.elements.min_age.valueAsNumber,high=form.elements.max_age.valueAsNumber;
 return {min_age:low===18?null:low,max_age:high===100?null:high};
}
function bindAgeRange(form){
 const track=form.querySelector('.age-track'),low=form.elements.min_age,high=form.elements.max_age;
 let drag=null;
 const at=e=>{
  const rect=track.getBoundingClientRect();
  return Math.max(18,Math.min(100,18+82*(e.clientX-rect.left-10)/(rect.width-20)));
 };
 function move(e){
  if(!drag||drag.id!==e.pointerId)return;
  const age=at(e);
  if(!drag.handle)drag.handle=age<drag.start?low:high;
  drag.handle.value=Math.round(age);
  form.oninput({target:drag.handle});
 }
 track.onpointerdown=e=>{
  if(!e.isPrimary||e.button!==0)return;
  const start=at(e),mid=(low.valueAsNumber+high.valueAsNumber)/2;
  const handle=low.value===high.value&&Math.abs(start-mid)<3?null:start<mid?low:high;
  drag={id:e.pointerId,start,handle};
  track.setPointerCapture(e.pointerId);
  if(handle)move(e);
 };
 track.onpointermove=move;
 track.onpointerup=track.onpointercancel=track.onlostpointercapture=()=>{drag=null};
 return changed=>{
  if(changed===high)high.value=Math.max(low.valueAsNumber,high.valueAsNumber);
  low.value=Math.min(99,low.valueAsNumber,high.valueAsNumber);
  const a=low.valueAsNumber,b=high.valueAsNumber;
  track.style.setProperty('--from',((a-18)/82*100)+'%');
  track.style.setProperty('--to',((b-18)/82*100)+'%');
  high.setAttribute('aria-valuetext',b===100?'No upper limit':b+' years');
  form.querySelector('#age-value').textContent=b===100?a+'+':a===b?String(a):a+'–'+b;
 };
}
function filterDialog(){
 const f=discoverFilters();
 dialog(`<div class="filters-title"><h2>Discover filters</h2><button type="button" aria-label="Close filters" class="close-icon" data-action="close-dialog">${icon('x')}</button></div>
 <form id="location-form">
 <div class="radius-block">
 <div class="radius-label"><label for="radius">Distance</label><output id="radius-value" for="radius"></output></div>
 <p>From ${E(profile.city)}, ${E(profile.country)}</p>
 <div class="filter-track"><input type="range" name="radius" id="radius" min="0" max="${radii.length-1}" step="1" value="${radii.indexOf(f.radius_km)}"></div>
 <div class="radius-ends" aria-hidden="true"><span>5 km</span><span>Nationwide</span></div></div>
 <div class="radius-block age-block" role="group" aria-labelledby="age-title">
 <div class="radius-label"><span id="age-title">Age range</span><output for="min_age max_age" id="age-value"></output></div>
 <div class="filter-track age-track">
 <input type="range" id="min_age" name="min_age" min="18" max="100" value="${f.min_age??18}" aria-label="Minimum age">
 <input type="range" id="max_age" name="max_age" min="18" max="100" value="${f.max_age??100}" aria-label="Maximum age">
 </div>
 <div class="radius-ends" aria-hidden="true"><span>18</span><span>Any age</span></div></div>
 <div class="filters-footer"><button type="button" class="btn secondary" data-action="clear-location">Reset</button><button type="submit" class="btn">Apply filters</button></div></form>`);
 const form=overlay.querySelector('form');
 const slider=form.elements.radius,updateAge=bindAgeRange(form);
 form.oninput=e=>{
  updateAge(e?.target);
  const radius_km=radii[slider.valueAsNumber];
  const label=radius_km?radius_km+' km':'Nationwide';
  slider.parentElement.style.setProperty('--to',(slider.valueAsNumber/(radii.length-1)*100)+'%');
  slider.setAttribute('aria-valuetext',label);
  form.querySelector('#radius-value').textContent=label;
 };
 form.oninput();
}
async function applyFilters(form){
 tabState.delete('discover');
 const next={...filterDefaults};
 if(form){
  Object.assign(next,selectedAges(form));
  next.radius_km=radii[form.elements.radius.valueAsNumber];
 }
 const key=locationKey();localFilters.set(key,next);
 try{if(form)localStorage.setItem(key,JSON.stringify(next));else localStorage.removeItem(key)}catch{}
 closeDialog();
 const main=root.querySelector('.discover-page'),layout=main?.querySelector('.discover-layout');
 if(!layout){root.querySelector('.deck')?.setAttribute('aria-busy','true');await navigate('discover');return}
 const count=activeFilters(next),filter=root.querySelector('.location-filter');
 filter.dataset.active=String(!!count);filter.setAttribute('aria-label','Discover filters'+(count?', '+count+' active':''));
 layout.innerHTML='<div class="loading-profile" role="status" aria-label="Loading profiles"></div>';
 window.scrollTo({top:0,behavior:'instant'});
 const request=viewRequest+1;
 try{
  await loadCandidates();
  if(request===viewRequest&&page==='discover'&&main.isConnected)renderDiscover(true);
 }catch{
  if(request===viewRequest&&main.isConnected)layout.innerHTML='<div class="status-panel"><h2>Couldn’t load profiles</h2><button class="btn full" data-action="refresh">Try again</button></div>';
 }
}
async function loadLikes(){
 const owner=user.id,request=++viewRequest,deciding=new Set(pendingDecisions);
 void fetchQuota().catch(()=>{});
 const data=await rpc('incoming_likes',{web_app:true});
 if(request!==viewRequest||owner!==user?.id||page!=='likes')return;
 likesExpiry=Infinity;
 const people=[...new Map((data.people||[]).map(p=>[p.id,p])).values()];
 await preparePhotos(people);
 if(request!==viewRequest||owner!==user?.id||page!=='likes')return;
 candidates=people.filter(p=>!deciding.has(p.id)&&!pendingDecisions.has(p.id)&&!matches.some(m=>m.person.id===p.id));
 setIncoming(candidates);incomingTotal=candidates.length;candidateIndex=-1;photoIndex=0;
}
function quietPage(kind,filters=0){
 if(kind==='discover'){
  const city=String(profile?.city||'').trim();
  return `<article class="profile-card vacant"><div class="profile-visual">
   <div class="vacant-copy">
    <h2>${filters?'No more profiles':'You’re all caught up'}</h2>
    <p>${filters?'Try a wider age range or distance.':'Check back later for new profiles '+(city?'near '+E(city):'nearby')+'.'}</p>
    <button class="btn secondary" data-action="refresh-passes">See passed profiles</button>
    ${filters?'<button class="btn ghost" data-action="clear-location">Reset filters</button>':''}
   </div>
  </div></article>`;
 }
 const likes=kind==='likes';
 return `<section class="quiet-hero">
  <h2>${likes?'No new likes yet':'No matches yet'}</h2>
  <p>${likes?'When someone taps Like on your profile, you’ll see them here.':'When you both tap Like, your chat will appear here.'}</p>
 </section>`;
}
const previewRequests=new WeakMap();
async function showPreview(element,p){
 if(!p?.locked)return;
 if(!previewRequests.has(p)){
  const preview=async()=>{
   if(review)return imgURL(p.preview);
   const {data}=await db.functions.invoke('like-preview',{body:{person:p.id}});
   if(data?.colors?.length!==432)return '';
   const canvas=document.createElement('canvas');canvas.width=9;canvas.height=12;
   canvas.getContext('2d').putImageData(new ImageData(new Uint8ClampedArray(data.colors),9,12),0,0);
   return canvas.toDataURL();
  };
  previewRequests.set(p,preview().catch(()=> ''));
 }
 const url=await previewRequests.get(p);
 if(!url){previewRequests.delete(p);return}
 const thumb=new Image();thumb.src=url;
 if(thumb.decode)await thumb.decode().catch(()=>{});
 if(element.isConnected)element.style.setProperty('--preview','url("'+url+'")');
}
const previewObserver=new IntersectionObserver(entries=>{
 for(const {target,isIntersecting} of entries)if(isIntersecting){
  previewObserver.unobserve(target);
  if(target.isConnected&&page==='likes')void showPreview(target,candidates.find(p=>String(p.id)===target.dataset.value));
 }
});
function likesPanel(){

 if(!incomingTotal)return `<div class="empty-likes">${quietPage('likes')}</div>`;
 return `<ul class="liked-grid">${candidates.map((p,i)=>{
  if(p.locked)return `<li><div class="liked-person locked-like" data-value="${E(p.id)}">
   ${glyph('lock','lock-symbol')}
   <button type="button" class="unlock-inline" data-action="confirm-unlock" data-value="${E(p.id)}" aria-label="Unlock profile for 1 like">Unlock for ${heartIcon()} 1</button>
  </div></li>`;
 const photo=imgURL(p.photos?.[0]);
  return `<li><button class="liked-person" data-action="open-like" data-value="${i}">
   <span class="liked-initial" aria-hidden="true">${E(p.name?.[0]||'')}</span>
   ${photo?`<img data-await-photo decoding="async" src="${photo}" alt="" loading="${i<6?'eager':'lazy'}" onerror="this.remove()">`:''}
   <span class="liked-caption"><strong>${E(p.name)}, ${E(p.age)}</strong>${p.city?`<small>${E(p.city)}</small>`:''}</span>
  </button></li>`;
 }).join('')}</ul>`;
}
let likesShown=20;
// Retain decoded images for a bounded window, never the entire feed.
const warmPhotos=new Map();
function warmProfiles(){
 const paths=[...(profile?.photos||[]),...candidates.slice(candidateIndex,candidateIndex+4).flatMap((p,i)=>p.photos?.slice(0,i<2?3:1)||[])];
 const urls=paths.map(path=>photoLinks.get(path)?.url||(path?.startsWith('data:')?path:null)).filter(Boolean);
 for(const url of warmPhotos.keys())if(!urls.includes(url))warmPhotos.delete(url);
 for(const url of urls){
  if(warmPhotos.has(url))continue;
  const img=new Image();
  img.decoding='async';
  img.src=url;
  warmPhotos.set(url,img);
  img.decode?.().catch(()=>{if(warmPhotos.get(url)===img)warmPhotos.delete(url)});
 }
}
function deckShell(own=false){
 const actions=own?`<button class="deck-edit" data-action="edit" aria-label="Edit profile">${glyph('edit')}</button><button class="claim" aria-label="${giftText()}" ${canClaim()?'':'disabled'}>${giftIcon()}<span class="gift-time"></span></button>`:
  `<button aria-label="Pass">${glyph('pass')}</button><button aria-label="Like" class="charge">${heartIcon()}</button>`;
 return `${top()}<main class="deck" data-view="${page}" data-owner-view="${own}"><section class="deck-card"></section>
 <div class="deck-actions">${actions}</div></main>`;
}
function bindProfileCard(card,person,readOnly,isBusy=()=>false){
 const fields=rows=>rows.map(([label,value])=>`<dt>${label}</dt><dd>${E(value||'—')}</dd>`).join('');
 const details=[
  fields([['Location',[person.city,person.country].filter(Boolean).join(', ')],['Who pays?',payLabels[person.pay]]]),
  fields([['Favourite food',person.likes?.join(', ')],['Food I dislike',person.dislikes?.join(', ')]]),
  fields([['Gender',genderLabels[person.gender]],['Interested in',genderLabels[person.want]||(person.fictional?'Everyone':'')]])
 ];
 warmProfiles();
 const initial=!card.photoBinding;
 const binding=card.photoBinding={};
 const feedback=card.querySelector('.deck-confirm');
 if(!card.querySelector('.deck-bars')||!!card.querySelector('.deck-menu')===readOnly){
  card.innerHTML=`<div class="deck-bars">${'<i></i>'.repeat(6)}</div>
   <div class="deck-name"></div>
   ${readOnly?'':'<button class="deck-menu" aria-label="Profile options">'+moreIcon+'</button>'}
   <dl class="deck-info" hidden></dl>`;
 }
 card.querySelectorAll(':scope > img').forEach(img=>img.remove());
 const identity=card.querySelector('.deck-name');
 const name=person.name+', '+(person.birthdate?yearsOld(person.birthdate):person.age);
 const images=person.photos.slice(0,3).map((path,i)=>{
  const src=photoLinks.get(path)?.url||imgURL(path);
  const cached=warmPhotos.get(src);
  const img=cached&&!cached.isConnected?cached:new Image();
  img.loading='eager';
  img.decoding='sync';
  img.fetchPriority='high';
  img.alt=person.name+' · '+(i+1);
  img.draggable=false;
  img.hidden=i!==0;
  if(src&&!img.src)img.src=src;
  if(src){
   if(!photoDecodes.has(img))img.setAttribute('data-await-photo','');
   card.prepend(img);
   void revealPhoto(img);
  }
  img.onerror=()=>img.remove();
  return img;
 });
 const preparing=images.some(img=>!img.src)?preparePhotos([person]).then(()=>{
  if(!identity.isConnected||card.photoBinding!==binding)return;
  images.forEach((img,i)=>{
   const src=photoLinks.get(person.photos[i])?.url;
   if(img.src||!src)return;
   img.setAttribute('data-await-photo','');
   img.src=src;
   card.prepend(img);
   void revealPhoto(img);
  });
 }).catch(()=>{}):null;
 if(initial&&images[0]&&(!images[0].src||images[0].hasAttribute('data-await-photo'))){
  card.classList.add('pending-card');
  const ready=images[0].src?revealPhoto(images[0]):preparing.then(()=>images[0].src?revealPhoto(images[0]):undefined);
  void ready.finally(()=>{if(card.photoBinding===binding)card.classList.remove('pending-card')});
 }else card.classList.remove('pending-card');
 const info=card.querySelector(':scope > dl'),bars=card.querySelectorAll('i');
 let section=-1;
 function updateHeader(){
  if(card.photoBinding!==binding)return;
  if(identity.textContent!==name)identity.textContent=name;
  bars.forEach((bar,i)=>bar.classList.toggle('viewed',i<=section));
 }
 if(feedback)feedback.onFinish=updateHeader;
 function show(index){
  if(isBusy()||index<0||index>5||section===index)return;
  const photo=index%3;
  if(section>=0&&images[section%3])images[section%3].hidden=true;
  if(images[photo])images[photo].hidden=false;
  section=index;
  if(!feedback?.isConnected)updateHeader();
  info.hidden=index<3;
  if(!info.hidden){info.innerHTML=details[photo];info.scrollTop=0}
 }
 show(0);

 function turnAt(x){
  if(isBusy())return;
  const rect=card.getBoundingClientRect();
  const previous=section;
  show(section+(x<rect.left+rect.width/2?-1:1));
  if(section!==previous)haptic('tap');
 }
 card.turnAt=turnAt;
 card.onclick=e=>{
  if(e.detail===0&&!e.target.closest('button'))turnAt(card.getBoundingClientRect().right);
 };
}
function renderDeck(person,ready,own=false){

 if(!person){
  root.innerHTML=deckShell(own);
  const empty=root.querySelector('.deck-card');
  empty.className='deck-empty';
  if(!ready){
   root.querySelector('.deck-actions').remove();
   empty.innerHTML='<strong>Account suspended</strong>';
   return;
  }
  empty.classList.add('caught');
  const city=String(profile?.city||'').trim();
  empty.innerHTML=`<div class="caught-content">${brandMark()}
  <h2>That’s everyone for now</h2>
  <p>Invite friends and discover more dinner dates ${city?'in '+E(city):'near you'}.</p>
  <button type="button" class="btn secondary invite" data-action="invite-friends">
   ${glyph('share')}
   Invite friends
  </button>
  <button type="button" class="btn secondary invite" data-action="refresh-passes">See passed profiles</button></div>`;
  root.querySelector('.deck-actions').remove();
  return;
 }
 if(root.querySelector('.deck')?.dataset.view!==page||root.querySelector('.deck')?.dataset.ownerView!==String(own)||!root.querySelector('.deck-card')||!root.querySelector('.deck-actions'))root.innerHTML=deckShell(own);
 root.querySelector('.deck').removeAttribute('aria-busy');
 const card=root.querySelector('.deck-card');
 const [pass,like]=root.querySelectorAll('.deck-actions button');
 let busy=false;
 bindProfileCard(card,person,own,()=>busy);
 if(own){like.onclick=()=>void claimDaily(like);syncWallet();void fetchQuota(true);return}
 card.querySelector('button').onclick=()=>{
  if(busy)return;
  safetyTarget=person;
  dialog(`${optionsHeader('Profile options')}
   ${settingsRow(icon('hide')+'Hide profile','block')}
   ${settingsRow(icon('report')+'Report profile','report')}`);
 };
 pass.onclick=()=>decide(false);
 like.onclick=()=>decide(true);
 function decide(yes){

  if(busy||afterMatch||root.inert||overlay.firstElementChild||(yes&&likeFeedback?.isConnected)||pendingDecisions.has(person.id)||person!==candidates[candidateIndex])return;
  if(yes&&!leftToday()){
   void openPremium(true);return;
  }
  busy=true;
  const marker=document.createElement('div');
  marker.className='deck-confirm';
  marker.style.color=yes?'var(--berry)':'white';
  marker.innerHTML=yes?heartIcon():glyph('pass','pass-marker');
  card.append(marker);


  submitDecision(person,yes,marker);
 }
}
let likeFeedback=null;
const pendingPasses=new Set();
const pendingDecisions=new Set();
async function submitDecision(person,yes,marker){
 const owner=user.id,people=candidates,fromLikes=page==='likes',slot=candidateIndex;
 pendingDecisions.add(person.id);
 if(incomingIds.has(person.id))setIncoming(Array.from(incomingIds,id=>({id})));
 const result=rpc('web_swipe',{target:person.id,decision:yes}).then(match=>({match}),error=>({error}));
 if(!yes){
  pendingPasses.add(result);
  void result.then(()=>pendingPasses.delete(result));
 }
 const source=page;
 const active=()=>user?.id===owner&&page===source&&candidates===people&&candidateIndex===slot&&people[slot]===person;
 const selectNext=()=>{
  if(fromLikes){
   people.splice(slot,1);incomingTotal=people.length;candidateIndex=-1;
  }else candidateIndex++;
 };
 const advance=()=>{
  if(user?.id!==owner||page!==source||candidates!==people)return;
  renderDiscover();
  if(!fromLikes&&candidateIndex>=100&&!people[candidateIndex]){
   void loadCandidates().then(()=>{if(page==='discover'&&user?.id===owner)renderDiscover()}).catch(()=>toast('Could not load profiles.'));
  }
 };
 // Keep the controls mounted when the next view will replace the whole deck.
 function finishDeck(marker){
  const deck=marker.closest('.deck');
  if(!deck||!(fromLikes||!people[slot+1]))return false;
  const actions=deck.querySelector('.deck-actions');
  actions.inert=true;
  const observer=new MutationObserver(()=>{
   if(marker.isConnected&&deck.contains(marker))return;
   observer.disconnect();
   if(deck.isConnected)advance();
  });
  observer.observe(deck,{childList:true,subtree:true});
  return true;
 }
 function pinFeedback(){
  // Keep the outgoing photo under the existing header until feedback ends.
  const photo=marker.parentElement.querySelector(':scope > img:not([hidden])');
  if(photo)marker.prepend(photo);
  const caption=marker.parentElement.querySelector(':scope > .deck-info:not([hidden])');
  if(caption){
   const copy=caption.cloneNode(true);
   copy.setAttribute('aria-hidden','true');
   marker.prepend(copy);
   copy.scrollTop=caption.scrollTop;
  }
  marker.style.isolation='isolate';
 }
 function removeFeedback(){
  marker.remove();
  marker.onFinish?.();
  marker.onFinish=null;
 }
 // A pass advances synchronously. Its X is visual feedback only.
 if(!yes&&active()){
  tabState.delete('discover');
  tabState.delete('likes');
  if(!reduceMotion()){
   pinFeedback();
   const clear=()=>{removeFeedback();document.removeEventListener('pointerdown',clear,true)};
   document.addEventListener('pointerdown',clear,true);
   setTimeout(clear,150);
  }else removeFeedback();
  selectNext();
  if(!finishDeck(marker))advance();
 }
 const {match,error}=await result;
 pendingDecisions.delete(person.id);
 if(user?.id!==owner)return;
 if(error)void refreshLikeDot();
 if(!yes){
  if(error){
   removeFeedback();
   clearTabs();
   if(candidates===people){
    people.push(person);
    if(fromLikes)incomingTotal=people.length;
    if(page===source&&(fromLikes?candidateIndex<0:candidateIndex===people.length-1)&&!overlay.firstElementChild&&!afterMatch)renderDiscover();
   }
   toast('Could not save pass. Please try again.');
  }
  return;
 }
 if(error){
  removeFeedback();
  if(active())renderDiscover();
  else{tabState.delete('discover');tabState.delete('likes')}
  if(error.message==='Daily like limit reached'){
   if(quota)quota.balance=0;
   void openPremium(true);
  }else toast(error.message||'Could not save decision.');
  return;
 }
 tabState.delete('matches');
 tabState.delete('likes');
 if(yes)void fetchQuota(true).catch(()=>{});
 if(match){
  matchRequest++;
  matches=[{id:match,person,last:null},...matches.filter(m=>m.id!==match)];
  if(page==='matches'&&!currentMatch){
   renderMatches();
   void loadMatches().then(()=>{if(page==='matches'&&!currentMatch)renderMatches()}).catch(()=>{});
  }
 }
 tabState.delete('discover');
 if(!active())return;
 selectNext();
 if(match&&!overlay.firstElementChild){
  removeFeedback();
  afterMatch=advance;
  matchDialog(person,match);
 }else{
  if(yes&&marker.isConnected&&!reduceMotion()){
   pinFeedback();
   likeFeedback=marker;
   const end=()=>{
    removeFeedback();
    if(likeFeedback===marker)likeFeedback=null;
    document.removeEventListener('pointerdown',interrupt,true);
   };
   function interrupt(e){
    if(!e.target.closest('.deck-actions .charge'))end();
   }
   document.addEventListener('pointerdown',interrupt,true);
   setTimeout(end,400);
  }else removeFeedback();
  if(!finishDeck(marker))advance();
 }
}
function renderDiscover(keepHeading=false){
 if(page==='likes'&&candidateIndex>=0&&candidates[candidateIndex]){
  renderDeck(candidates[candidateIndex],true);return;
 }
 if(page==='discover'){
  const approved=profile?.moderation_status==='approved';
  renderDeck(approved?candidates[candidateIndex]:null,approved);
  return;
 }
 const html=`${top()}<main class="app discover-page likes-list"><div class="discover-layout"><section>${profile?.moderation_status==='approved'?likesPanel():'<section class="status-panel"><h2>Account suspended</h2></section>'}</section></div></main>`;
 const main=root.querySelector('.likes-list')||(keepHeading&&root.querySelector('.discover-page'));
 if(main){
  const template=document.createElement('template');template.innerHTML=html;
  main.classList.remove('has-candidate');main.classList.add('likes-list');
  if(deferListRefresh(main,refreshLikesWhenIdle))return;
  const offset=main.scrollTop;
  main.querySelector('.discover-layout').replaceWith(template.content.querySelector('.discover-layout'));
  if(offset>0&&main.scrollTop!==offset)main.scrollTop=offset;
  const header=root.querySelector('.top');
  if(header)header.outerHTML=top();
 }else root.innerHTML=html;
 scrollState(root.querySelector(".likes-list"),refreshLikesWhenIdle);
 previewObserver.disconnect();
 const previews=[];
 for(const el of root.querySelectorAll('.locked-like')){
  if(el.getBoundingClientRect().top<innerHeight)previews.push(showPreview(el,candidates.find(p=>String(p.id)===el.dataset.value)));
  else previewObserver.observe(el);
 }
 prepareListImages(root.querySelector('.liked-grid'),previews);
}
function matchSignal(id){
 const invite=plannedDates?.find(d=>d.match_id===id&&d.status==='pending'&&Date.parse(d.meeting_at)>Date.now());
 if(!invite)return {kind:'',preview:'',action:''};
 const mine=invite.proposer===user.id;
 const label=mine?'View':'Respond';
 return {kind:mine?'sent':'incoming',preview:mine?'Invite sent':'Date invitation',action:`<button class="invite-action" data-action="open-match" data-invitation data-value="${E(id)}" aria-label="${mine?'View sent invitation':'Respond to invitation'}">${label}</button>`};
}
// Native scrolling within the list. Only animate the pull beyond the top.
function enableInboxPull(el){
 if(!CSS.supports('overscroll-behavior-y','none'))return;
 let pull=0,lastY=null,frame=0,time=0;
 function paint(y){
  pull=y;
  if(el.firstElementChild)el.firstElementChild.style.transform=y?'translate3d(0,'+y+'px,0)':'';
 }
 function step(now){
  if(!el.isConnected)return;
  const next=pull*Math.exp(-(now-time)/85);
  time=now;
  if(next<0.4){paint(0);frame=0;return}
  paint(next);frame=requestAnimationFrame(step);
 }
 function release(){
  lastY=null;
  if(frame||!pull)return;
  time=performance.now();frame=requestAnimationFrame(step);
 }
 el.addEventListener('touchstart',e=>{
  if(e.touches.length!==1){release();return}
  cancelAnimationFrame(frame);frame=0;
  lastY=e.touches[0].clientY;
 },{passive:true});
 el.addEventListener('touchmove',e=>{
  if(lastY===null||e.touches.length!==1)return;
  const y=e.touches[0].clientY,dy=y-lastY;
  lastY=y;
  if(el.scrollTop>0||(!pull&&dy<=0))return;
  if(e.cancelable)e.preventDefault();
  const next=pull+dy*(dy>0 ? .48/(1+pull/55):1);
  paint(Math.max(0,Math.min(112,next)));
  if(next<0&&e.cancelable)el.scrollTop=-next;
 },{passive:false});
 for(const name of ['touchend','touchcancel'])el.addEventListener(name,release,{passive:true});
 el.style.overscrollBehaviorY='none';
}
function renderMatches(){
 const m=matches.find(x=>x.id===currentMatch);
 if(m){renderConversation(m);return}
 currentMatch=null;
 const previous=root.querySelector('.inbox');
 if(previous&&deferListRefresh(previous,refreshInboxWhenIdle))return;
 const upcoming=datesList();
 const rows=`${upcoming}${matches.length?`<section class="conversation-list" aria-label="Conversations"><h2>Conversations</h2>
 ${matches.map(x=>{const signal=matchSignal(x.id);return `<div class="match-row ${signal.kind}"><button class="avatar-link" aria-label="View ${E(x.person.name)}’s profile" data-action="match-profile" data-value="${E(x.id)}"><span class="match-portrait">${avatar(x.person)}</span></button><button class="chat-link" data-action="open-match" data-value="${E(x.id)}">
 <span class="meta"><strong>${E(x.person.name)}</strong><span class="snippet">${E(signal.preview||x.last||'Say hello')}</span></span>${signal.action?'':rowArrow}</button>${signal.action}</div>`}).join('')}</section>`:
 quietPage('matches')}`;
 let inbox=previous;
 if(!inbox){
  root.innerHTML=top()+'<main class="app inbox"></main>';
  inbox=root.querySelector('.inbox');
  scrollState(inbox,refreshInboxWhenIdle);
  enableInboxPull(inbox);
 }else{
  const header=root.querySelector('.top');
  if(header)header.outerHTML=top();
 }
 if(inbox.lastRows===rows){updateChatDots();return}
 const offset=Math.max(0,inbox.scrollTop);
 const topEdge=inbox.getBoundingClientRect().top;
 const visible=offset>0?[...inbox.querySelectorAll('.avatar-link')].find(el=>el.getBoundingClientRect().bottom>topEdge):null;
 const before=visible?.getBoundingClientRect().top;
 inbox.lastRows=rows;
 inbox.innerHTML='<div class="inbox-content">'+rows+'</div>';
 if(offset>0){
  const anchor=visible&&[...inbox.querySelectorAll('.avatar-link')].find(el=>el.dataset.value===visible.dataset.value);
  const delta=anchor?anchor.getBoundingClientRect().top-before:offset-inbox.scrollTop;
  if(Math.abs(delta)>1)inbox.scrollTop+=delta;
 }
 if(previous)inbox.querySelectorAll('img[data-await-photo]').forEach(img=>revealPhoto(img));
 else prepareListImages(inbox);
 updateChatDots();
}
function renderConversation(m,pending=false){
 const p=m.person;
 root.innerHTML=`<main class="conversation" aria-label="Conversation with ${E(p.name)}">
 <header class="conversation-head">
 <button type="button" class="thread-back" data-action="close-chat" aria-label="Back to matches">${rowArrow}</button>
 <button type="button" class="thread-person" data-action="view-match" aria-label="View ${E(p.name)}’s profile">
 ${avatar(p)}<span class="thread-name"><strong>${E(p.name)}</strong></span></button>
 <button type="button" class="thread-menu" data-action="safety" aria-label="Conversation options" aria-haspopup="dialog">${moreIcon}</button>
 </header>
 <section class="chat-body" id="chat-body" role="log" aria-label="Messages"></section>
 <form class="chat-form" id="chat-form" data-chat="${E(m.id)}">
 <button class="chat-calendar" type="button" data-action="propose-meetup" aria-label="Plan a date" title="Plan a date">${glyph('calendar')}</button>
 <input class="input" name="message" placeholder="Write a message…" maxlength="2000" required autocomplete="off" aria-label="Message">
 <button class="btn" type="submit" aria-label="Send message">${glyph('send')}</button>
 </form></main>`;
 alignChat();
 if(pending){
  const body=root.querySelector('.chat-body');
  body.setAttribute('aria-busy','true');
  body.innerHTML='<div class="thread-wait" role="status">Loading conversation…</div>';

  root.querySelector('.chat-form').inert=true;
 }else renderMessages(true);
}
function viewMatchProfile(id=currentMatch){
 const back=root.querySelector('.conversation-head .thread-back')?.getBoundingClientRect();
 const person=matches.find(x=>x.id===id)?.person;
 if(!person)return;
 photoIndex=0;
 dialog(`<main class="app discover-page own-preview match-profile">
 <div class="match-profile-top"><button type="button" data-action="close-dialog" class="thread-back" aria-label="${currentMatch?'Back to conversation':'Back to matches'}" >${rowArrow}</button><strong>Profile</strong></div>
 <section class="deck-card"></section>
 </main>`);
 const profileBack=overlay.querySelector('.match-profile-top .thread-back');
 if(back){
  const rect=profileBack.getBoundingClientRect();
  profileBack.style.translate=(back.left-rect.left)+'px '+(back.top-rect.top)+'px';
 }
 bindProfileCard(overlay.querySelector(".deck-card"),person,true);
}
function meetupStatus(m){return m.status==='pending'&&new Date(m.meeting_at).getTime()<=Date.now()?'expired':m.status}
function invitationBill(m,mine){
 if(typeof m.inviter_pays!=='boolean')return '';
 const label=m.inviter_pays?(mine?'You offered to pay':'Your date offered to pay'):(mine?'You asked your date to pay':'Your date asks you to pay');
 return `<div><strong>${label}</strong></div>`;
}
function meetupCard(m){const mine=m.proposer===user.id, status=meetupStatus(m), labels={pending:'Awaiting acceptance',accepted:'Accepted',declined:'Declined',cancelled:'Cancelled',expired:'Expired'}, date=new Date(m.meeting_at).toLocaleString([], {weekday:'short',day:'numeric',month:'short',year:'numeric',hour:'2-digit',minute:'2-digit',timeZoneName:'short'});let actions='';const action=(label,v,primary=false)=>`<button class="btn ${primary?'':'secondary'}" data-action="meetup-response" data-value="${E(v)}" data-id="${E(m.id)}">${label}</button>`;if(status==='pending'){actions=mine?action('Withdraw invitation','cancelled'):action('Decline','declined')+action('Accept date','accepted',true);}else if(status==='accepted'&&new Date(m.meeting_at).getTime()>Date.now())actions=action('Cancel date','cancelled');return `<article id="invitation-${E(m.id)}" class="meetup-card ${mine?'mine':''}"><div class="meetup-card-head"><span>${icon('pin')} Date invitation</span><span class="meetup-state ${E(status)}">${labels[status]||'Unknown'}</span></div><div class="meetup-details"><div><strong>${E(m.meeting_place)}</strong></div><div><strong>${E(date)}</strong></div>${invitationBill(m,mine)}${m.restaurant?`<div><small>Restaurant afterwards</small><strong>${E(m.restaurant)}</strong></div>`:''}</div>${actions?`<div class="meetup-actions">${actions}</div>`:''}<time>${E(new Date(m.created_at).toLocaleTimeString([],{hour:'2-digit',minute:'2-digit'}))}</time></article>`}
function pinnedDate(){
 return meetups.find(m=>m.match_id===currentMatch&&['pending','accepted'].includes(m.status)&&Date.parse(m.meeting_at)>Date.now());
}
function jumpToDate(){
 const m=pinnedDate();
 if(m)document.getElementById('invitation-'+m.id)?.scrollIntoView({block:'center',behavior:reduceMotion()?'instant':'smooth'});
 else updateDateSummary();
}
function updateDateSummary(){
 const calendar=root.querySelector('.chat-calendar');
 if(!calendar)return;
 const date=pinnedDate();
 const label=!date?'Plan a date':date.status==='accepted'?'View confirmed date':'View invitation';
 calendar.title=label;
 calendar.setAttribute('aria-label',label);
 calendar.classList.toggle('has-date',!!date);
}
function chatWelcome(){
 const person=matches.find(m=>m.id===currentMatch)?.person;
 return person?`<div class="chat-greeting">
  <button type="button" data-action="view-match" aria-label="View ${E(person.name)}’s profile">${avatar(person)}</button>
  <strong>Say hi to ${E(person.name)}</strong></div>`:'';
}
function chatItem(message,index,items){
 if(message.kind==='meetup')return meetupCard(message);
 const next=items[index+1];
 const grouped=next?.kind==='message'&&next.sender===message.sender&&
  Date.parse(next.created_at)-Date.parse(message.created_at)<300000;
 const time=new Date(message.created_at).toLocaleTimeString([],{hour:'2-digit',minute:'2-digit'});
 const classes=['bubble'];
 if(message.sender===user.id)classes.push('mine');
 if(grouped)classes.push('grouped');
 return `<div class="${classes.join(' ')}">${E(message.body)}${grouped?'':'<time>'+E(time)+'</time>'}</div>`;
}
// Keep existing message elements in place during polling and native momentum.
function scrollState(el,refresh){

 if(el.foodDateScroll)return el.foodDateScroll;
 const state={touching:false,scrolling:false,pending:false,timer:null};
 el.foodDateScroll=state;
 function settle(){
  clearTimeout(state.timer);
  state.timer=setTimeout(()=>{
   if(state.touching||!el.isConnected)return;
   if(el.querySelector(':scope > .inbox-content')?.style.transform){settle();return}
   // WKWebView can report offsets beyond either end while bouncing.
   if(el.scrollTop<-.5||el.scrollTop>el.scrollHeight-el.clientHeight+.5){
    if(state.pending)settle();
    return;
   }
   state.scrolling=false;
   if(state.pending&&el.isConnected){
    state.pending=false;
    refresh();
   }
  },160);
 }
 el.addEventListener('touchstart',()=>{state.touching=true;clearTimeout(state.timer)},{passive:true});
 for(const event of ['touchend','touchcancel'])el.addEventListener(event,()=>{
  state.touching=false;state.scrolling=true;settle();
 },{passive:true});
 for(const event of ['scroll','wheel'])el.addEventListener(event,()=>{
  state.scrolling=true;settle();
 },{passive:true});
 return state;
}
function renderMessages(force=false){
 const el=document.getElementById('chat-body');
 if(!el)return;
 updateDateSummary();
 const state=scrollState(el,()=>renderMessages());
 if(!force&&(state.touching||state.scrolling)){state.pending=true;return}
 state.pending=false;
 const nearBottom=el.scrollHeight-el.scrollTop-el.clientHeight<=64;
 const viewportTop=el.getBoundingClientRect().top;
 const anchor=Array.from(el.children).find(node=>node.getBoundingClientRect().bottom>viewportTop);
 const anchorTop=anchor?.getBoundingClientRect().top;
 const items=[...messages.map(x=>({...x,kind:'message'})),
  ...meetups.filter(m=>m.match_id===currentMatch).map(x=>({...x,kind:'meetup'}))]
  .sort((a,b)=>new Date(a.created_at)-new Date(b.created_at));
 const entries=items.length?items.map((item,i)=>({
  key:item.kind+':'+item.id,html:chatItem(item,i,items)
 })): [{key:'welcome',html:chatWelcome()}];
 const existing=new Map(Array.from(el.children,node=>[node.dataset.chatKey,node]));
 let cursor=el.firstElementChild;
 for(const entry of entries){
  if(!entry.html)continue;
  let node=existing.get(entry.key);
  if(!node||node.chatHTML!==entry.html){
   const template=document.createElement('template');
   template.innerHTML=entry.html;
   const next=template.content.firstElementChild;
   if(!next)continue;
   next.dataset.chatKey=entry.key;next.chatHTML=entry.html;
   if(node){
    if(cursor===node)cursor=next;
    node.replaceWith(next);
   }
   node=next;
  }
  if(node!==cursor)el.insertBefore(node,cursor);
  cursor=node.nextElementSibling;
  existing.delete(entry.key);
 }
 for(const node of existing.values())node.remove();
 if(force||nearBottom){
  el.scrollTop=items.length?el.scrollHeight:0;
 }else if(anchor?.isConnected&&anchorTop!==undefined){
  const delta=anchor.getBoundingClientRect().top-anchorTop;
  if(Math.abs(delta)>1)el.scrollTop+=delta;
 }
}
function proposeMeetup(){
 if(!currentMatch)return;
 const localDay=offset=>{
  const d=new Date();d.setDate(d.getDate()+offset);
  return [d.getFullYear(),String(d.getMonth()+1).padStart(2,'0'),String(d.getDate()).padStart(2,'0')].join('-');
 };
 dialog(`<div class="filters-title"><h2>Plan a date</h2><button type="button" class="close-icon" aria-label="Close" data-action="close-dialog">${icon('x')}</button></div>
 <form id="meetup-form" class="meetup-form" data-match="${E(currentMatch)}">
 <div class="field"><label for="meeting-place">Where will you meet?</label><input id="meeting-place" name="place" placeholder="A café or public meeting point" required maxlength="250"></div>
 <div class="date-fields">
 <div class="field"><label for="meeting-date">Date</label><input id="meeting-date" name="date" type="date" min="${localDay(0)}" required></div>
 <div class="field"><label for="meeting-time">Time</label><input id="meeting-time" name="time" type="time" required></div>
 </div>
 <details><summary>Add a restaurant</summary><div class="field"><label class="sr-only" for="restaurant">Restaurant</label><input id="restaurant" name="restaurant" maxlength="250" placeholder="Restaurant name or address"></div></details>
 <fieldset class="filter-group bill-choice"><legend>Who pays?</legend><div>
 <label><input type="radio" name="payer" value="me" required><span>I’ll pay</span></label>
 <label><input type="radio" name="payer" value="date" required><span>My date pays</span></label></div></fieldset>
 <p class="meetup-form-note" aria-live="polite"></p><button type="submit" class="btn full">Send date invitation</button></form>`);
 const form=overlay.querySelector('#meetup-form'),date=form.elements.date,time=form.elements.time;
 function sync(){
  const when=new Date(date.value+'T'+time.value);
  const past=when.getTime()<=Date.now();
  time.setCustomValidity(past?'Choose a future time.':'');
  form.querySelector('.meetup-form-note').textContent=past?'Choose a future time.':Number.isFinite(when.getTime())?when.toLocaleString(undefined,{weekday:'short',month:'short',day:'numeric',hour:'2-digit',minute:'2-digit',timeZoneName:'short'}):'Choose a date and time in your local time zone.';
 }
 for(const field of [date,time]){
  field.oninput=sync;
  field.onclick=()=>{try{field.showPicker?.()}catch{}};
 }
 sync();
}
async function submitMeetup(form){const f=new FormData(form),id=form.dataset.match;if(!id||id!==currentMatch)throw Error('Open the conversation again.');const payer=f.get('payer');
 if(!['me','date'].includes(payer))throw Error('Choose who pays.');
 const paying=payer==='me';
 const place=String(f.get('place')).trim(),restaurant=String(f.get('restaurant')).trim(),date=new Date(`${f.get('date')}T${f.get('time')}`);if(!place||!Number.isFinite(date.getTime())||date.getTime()<=Date.now())throw Error('Choose a meeting place and a future date and time.');if(restaurant&&restaurant.toLowerCase()===place.toLowerCase())throw Error('Choose a meeting point separate from the restaurant.');await rpc('send_date_invitation',{match_key:id,place,paying,meeting_time:date.toISOString(),restaurant_name:restaurant||null});closeDialog();await Promise.all([loadMessages(id),loadMatches()]);renderMessages(true);toast('Date invitation sent.')}
function confirmMeetup(id,status){
 const m=meetups.find(x=>x.id===id&&x.match_id===currentMatch);
 if(!m)return;
 const action={accepted:'Accept date',declined:'Decline date',cancelled:meetupStatus(m)==='pending'?'Withdraw invitation':'Cancel date'}[status];
 if(!action)return;
 const when=new Date(m.meeting_at).toLocaleString([],{weekday:'short',month:'short',day:'numeric',hour:'2-digit',minute:'2-digit'});
 dialog(`${optionsHeader(action+'?')}<p><strong>${E(m.meeting_place)}</strong><br>${E(when)}</p>

 <div class="dialog-actions"><button type="button" class="btn secondary" data-action="close-dialog">Back</button>
 <button type="button" class="btn" data-action="confirm-meetup-response" data-id="${E(id)}" data-value="${E(status)}">${action}</button></div>`);
}
async function respondMeetup(id,status){const matchId=currentMatch,m=meetups.find(x=>x.id===id&&x.match_id===matchId);if(!m)return;
 await rpc('respond_meetup',{meetup_key:id,new_status:status});refreshAlerts();await Promise.all([loadMessages(matchId),loadMatches()]);toast(status==='accepted'?'Meetup accepted.':status==='declined'?'Meetup declined.':'Meetup cancelled.')}

function render(){queueMicrotask(openPendingReward);if(!user&&signupOpen)renderSetup();else if(!user)renderAuth();else if(!profile||editing)renderSetup();else if(page==='profile')renderOwnProfile();else if(page==='settings')renderSettings();else if(page==='feedback')renderFeedback();else if(page==='discover')renderDiscover();else if(page==='matches')renderMatches();else renderDiscover()}
function rememberPending(email){try{sessionStorage.setItem('fooddate.pending-signup',JSON.stringify({email,draft,createdAt:Date.now()}));return true}catch{return false}}
function pendingFor(email){try{const p=JSON.parse(sessionStorage.getItem('fooddate.pending-signup')||'null');if(p&&Date.now()-p.createdAt>86400000){clearPending();return null}return p&&p.email===String(email||'').toLowerCase()?p.draft:null}catch{return null}}
function clearPending(){try{sessionStorage.removeItem('fooddate.pending-signup')}catch{}}
let signupPage=0;
let windowHeight=innerHeight,layoutWidth=innerWidth;
let keyboardFrame=0,iosInset=null;
// Flutter supplies the animated iOS inset. Apply it in the same callback.
window.foodDateKeyboard=inset=>{
 iosInset=inset;
 if(root.querySelector('.conversation'))alignChat();
 else alignForm();
};
function sizeSignup(){
 const flow=root.querySelector('.signup-flow,.entry:has(#auth-form)');
 if(!flow)return;
 flow.style.setProperty('--signup-height',windowHeight+'px');
 flow.classList.toggle('compact',windowHeight<610);
 flow.classList.toggle('short',windowHeight<420);
}
function alignChat(){
 const viewport=window.visualViewport;
 const height=iosInset===null?Math.min(innerHeight,viewport?.height||innerHeight):Math.max(0,innerHeight-iosInset);
 const offset=viewport?.offsetTop||0;
 const focused=document.activeElement;
 const typing=focused?.matches('input,textarea,select');
 if(layoutWidth!==innerWidth||(!typing&&height>=windowHeight-60)){
  layoutWidth=innerWidth;windowHeight=innerHeight;
 }
 const style=document.documentElement.style;
 style.setProperty('--page-offset',offset+'px');
 style.setProperty('--keyboard-cover',Math.max(0,windowHeight-height)+'px');
 style.setProperty('--layout-height',windowHeight+'px');
 const chat=root.querySelector('.conversation');
 if(chat){
  if(chat.safeBottom==null||chat.safeWidth!==innerWidth){
   chat.safeWidth=innerWidth;
   chat.safeBottom=parseFloat(getComputedStyle(chat.querySelector('.chat-form')).paddingBottom)-8;
  }
  const safe=chat.safeBottom;
  const lift=Math.max(0,windowHeight-height-safe);
  if(chat.keyboardLift!==lift){
   chat.keyboardLift=lift;
   chat.style.setProperty('--keyboard-lift',lift+'px');
  }
 }
 let done=document.querySelector('.keyboard-done');
 if(typing&&focused.closest('.profile-editor,#meetup-form')&&(nativeApp||windowHeight-height>90)){
  if(!done){
   done=document.createElement('div');done.className='keyboard-done';
   done.innerHTML='<button type="button">Done</button>';
   done.querySelector('button').onclick=()=>{done.field?.blur();done.remove()};
   document.body.append(done);
  }
  done.field=focused;
  done.style.bottom=Math.max(0,innerHeight-height-offset)+'px';
 }else done?.remove();
}
function alignForm(){
 if(keyboardFrame)return;
 keyboardFrame=requestAnimationFrame(()=>{keyboardFrame=0;alignChat();sizeSignup()});
}
window.visualViewport?.addEventListener('resize',alignForm);
window.visualViewport?.addEventListener('scroll',alignForm);
document.addEventListener('focusin',e=>{
 if(e.target.matches('.profile-editor input,#meetup-form input'))e.target.enterKeyHint='done';
 alignForm();
});
document.addEventListener('keydown',e=>{
 if(e.key==='Enter'&&!e.isComposing&&e.target.matches('.profile-editor input,#meetup-form input')&&e.target.getAttribute('aria-expanded')!=='true'){
  e.preventDefault();e.target.blur();
 }
});
document.addEventListener('focusout',alignForm);
window.addEventListener('resize',alignForm);
function syncSignupPage(){
 if(editing)return;
 sizeSignup();
 const form=root.querySelector('#setup-form');
 const sections=[...form.querySelectorAll(':scope > .setup-section')];
 const last=sections.length-1;
 signupPage=Math.min(last,Math.max(0,signupPage));
 sections.forEach((section,i)=>{
  section.hidden=i!==signupPage;
  section.classList.add('wizard-page');
 });
 form.querySelector('.setup-submit').textContent=signupPage<last?'Next':user?'Start discovering':'Create account';
 const heading=root.querySelector('.setup-header');
 const label=sections[signupPage].querySelector('h2').textContent;
 const next=form.querySelector('.setup-submit');
 if(!form.querySelector('.step-buttons')){
  const actions=document.createElement('div');actions.className='step-buttons';
  actions.innerHTML='<button type="button" class="btn secondary">Back</button>';
  next.before(actions);actions.append(next);
 }
 form.querySelector('.step-buttons button').dataset.action=signupPage?'signup-back':user?'exit-setup':'philosophy-back';
 heading.innerHTML=`<h1>${signupPage===0&&!user?'Create account':E(label)}</h1>${brandMark()}`;
 let track=root.querySelector('.step-track');
 if(!track){
  track=document.createElement('div');track.className='step-track';track.setAttribute('aria-hidden','true');heading.after(track);
 }
 track.innerHTML=sections.map((_,i)=>i<=signupPage?'<i class="done"></i>':'<i></i>').join('');
}
function startSignup(){signupPage=0;signupOpen=true;credentials={email:'',password:'',consent:false};draft=blank();editing=false;renderSetup();window.scrollTo(0,0)}
async function loadProfile(){signupPage=0;clearTabs();{const {data,error:e}=await db.from('profiles').select('*').eq('id',user.id).maybeSingle();if(e)throw e;profile=data||null}draft=profile?structuredClone(profile):pendingFor(user.email)||blank();step=0;editing=false;signupOpen=false;page='discover';if(profile){if(appleClient)void applePass('recover').then(window.syncAppleOffer);if(androidClient)void playCall('recover').catch(()=>{});syncDevice("refresh").catch(()=>{});if(pendingFor(user.email))clearPending();pendingTab('discover');const seq=navSequence;await loadCandidates();if(seq!==navSequence)return}else if(pendingFor(user.email)){try{await saveProfile();return}catch(e){renderSetup();error('Account verified. Finish saving your profile: '+e.message);return}}render()}
// A local, disposable store-review session. No Supabase identity, mail, messages or purchases.
const reviewerEmail='review@fooddate.example';
let review=null;
const reviewKey='fooddate.reviewer.v1';
function saveReviewTab(){
 if(!review||user?.email!==reviewerEmail)return;
 const {threads,plans,blocked,seen,passed,plus,used}=review;
 const snapshot={id:user.id,profile,threads,plans,likeReset:review.likeReset,blocked:[...blocked],seen:[...seen],passed:[...passed],dismissed:[...review.dismissed],plus,used};
 try{localStorage.setItem(reviewKey,JSON.stringify(snapshot))}
 catch{try{localStorage.setItem(reviewKey,JSON.stringify({id:user.id}))}catch{}}
}
function reviewTab(){
 try{
  const saved=JSON.parse(localStorage.getItem(reviewKey));
  if(/^review-[a-f0-9-]{36}$/.test(saved?.id))return saved;
 }catch{}
 return null;
}
window.addEventListener('pagehide',saveReviewTab);
document.addEventListener('visibilitychange',()=>{
 if(document.hidden)saveReviewTab();
 else if(user){refreshGift();void fetchQuota(true).catch(()=>{})}
});
async function startReview(password){
 const digest=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(password));
 if(Array.from(new Uint8Array(digest),b=>b.toString(16).padStart(2,'0')).join('')!=='9561eeaa5c9389a7f28a2cde5109a7e99007b8087a08e1ac21a83c8604b534ed')throw Error('Incorrect email or password.');
 return openReviewTab(null);
}
async function openReviewTab(saved){clearTabs();
 if(user||review)return;
 const account={id:saved?.id||'review-'+crypto.randomUUID(),email:reviewerEmail};
 const photos=[0,1,2].map(i=>{
  const key='review-photo-'+i;
  photoLinks.set(key,{url:'https://fooddate.app/samples/portraits/11-'+i+'.jpg?v=51',until:Infinity});return key;
 });
 const me={id:account.id,name:'Alex',birthdate:'1997-04-16',gender:'man',want:'all',city:'Zürich',country:'Switzerland',pay:'any',photos,likes:['Dim sum, gelato and strong coffee'],dislikes:['Liquorice'],moderation_status:'approved'};
 const people=swissCards(me,filterDefaults).sort((a,b)=>Number(a.id.slice(7))-Number(b.id.slice(7)));
 const state={me,people,threads:[],plans:[],blocked:new Set(),seen:new Set(),passed:new Set(),dismissed:new Set(),likes:new Set(people.slice(7,10).map(p=>p.id)),plus:false,used:0};
 const at=minutes=>new Date(Date.now()+minutes*60000).toISOString();
 const likeKey='fooddate.review.wallet';
 state.creditApple=(id,sku)=>{
  const count=previewPlans.find(([amount])=>'fooddate_hearts_'+amount===sku)?.[0];
  if(!count||!id)throw Error();
  const wallet=JSON.parse(localStorage.getItem(likeKey)||'{"balance":0}');
  wallet.receipts??=[];
  if(wallet.receipts.includes(id))return;
  wallet.receipts.push(id);
  wallet.balance+=Number(count);
  localStorage.setItem(likeKey,JSON.stringify(wallet));
 };
 function reviewWallet(claim=false,spend=false){
  const wallet=JSON.parse(localStorage.getItem(likeKey)||'{"balance":0}');
  if(wallet.reset&&!wallet.halfDay)wallet.reset-=43200000;
  wallet.halfDay=true;
  const gift=5*Math.max(state.factor||1,Date.parse(state.doubleUntil)>Date.now()?2:1);
  const awarded=claim&&(!wallet.reset||Date.now()>=wallet.reset);
  if(awarded){
   wallet.balance+=gift;
   wallet.reset=Date.now()+43200000;
  }
  if(typeof spend==='string'){
   wallet.opened??=[];
   if(!wallet.opened.includes(spend)){
    if(wallet.balance<1)throw Error('Insufficient balance');
    wallet.balance-=1;wallet.opened.push(spend);
   }
  }else if(spend){if(!wallet.balance)throw Error('Daily like limit reached');wallet.balance--}
  if(claim||spend)localStorage.setItem(likeKey,JSON.stringify(wallet));
  return {gift_factor:state.factor||1,double_until:state.doubleUntil,balance:wallet.balance,awarded,amount:awarded?gift:0,gift,claimable:!wallet.reset||Date.now()>=wallet.reset,reset:new Date(wallet.reset||0).toISOString()};

 }
 const thread=(person,lines,minutes)=>{
  const id='chat-'+person.id;
  const rows=lines.map((line,i)=>({id:crypto.randomUUID(),match_id:id,sender:line.startsWith('>')?me.id:person.id,body:line.replace(/^>/,''),created_at:at(-minutes-(lines.length-i)*4)}));
  state.threads.push({id,person,rows,updated:Date.now()-minutes*60000});
  state.seen.add(person.id);return id;
 };
 const plan=(index,status,hours,place,restaurant,mine,pays)=>{
  const t=state.threads[index];
  state.plans.push({id:crypto.randomUUID(),match_id:t.id,status,meeting_place:place,restaurant,proposer:mine?me.id:t.person.id,inviter_pays:pays,meeting_at:at(hours*60),created_at:at(-Math.max(10,(Date.now()-t.updated)/60000+2,-hours*60+120))});
 };
 thread(people[0],['I found a little pasta place near the lake.','>Fresh tagliatelle? Count me in.','Yes! Shall we meet by the opera house?'],5);
 thread(people[1],['>Coffee and a walk by the lake?','Sounds perfect. I know a quiet spot.','>Great, see you there!'],24);
 thread(people[2],['Is brunch your thing?','>Always. I’ll send you the details.'],58);
 thread(people[3],[],84);
 thread(people[4],['>Have you tried the weekend market?','I’m away this weekend. Next week instead?'],210);
 thread(people[6],['>Did you ever try that ramen place?','Yes! The mushroom broth was incredible.'],3000);
 plan(0,'pending',26,'Opera House entrance','Pasta by the Lake',false,true);
 plan(1,'accepted',18,'Zug boat pier','Lakeside Café',true,true);
 plan(2,'pending',52,'Winterthur station clock','Sunday Brunch',true,false);
 plan(4,'declined',72,'Market square','',true,true);
 plan(5,'pending',-24,'Basel station','Ramen Bar',false,true);
 state.addThread=thread;
 state.available=p=>!state.seen.has(p.id)&&!state.passed.has(p.id)&&!state.blocked.has(p.id);
 state.send=({match_id,body})=>{
  const t=state.threads.find(t=>t.id===match_id);
  if(!t)throw Error('Conversation unavailable.');
  t.rows.push({id:crypto.randomUUID(),match_id,sender:me.id,body,created_at:at(0)});t.updated=Date.now();
 };
 state.action=(name,a={})=>{
  switch(name){
   case 'claim_hearts':return reviewWallet(true);
   case 'heart_status':return reviewWallet();
   case 'my_alerts':return state.threads.flatMap(t=>{
    const row=t.rows.at(-1);
    return row&&row.sender!==me.id?[{kind:'message',chat:t.id,event_time:row.created_at}]:[];
   });
   case 'touch_presence':return [];
   case 'reveal_like':return reviewWallet(false,String(a.person));
   case 'incoming_likes':{
    const people=state.people.filter(p=>state.available(p)&&state.likes.has(p.id)&&!state.dismissed.has(p.id));
    const opened=JSON.parse(localStorage.getItem(likeKey)||'{}').opened||[];
    return {total:people.length,people:people.map(p=>opened.includes(String(p.id))?p:{id:p.id,locked:true,photos:[],preview:p.photos?.[0]})};
   }
   case 'reset_discovery_passes':for(const id of state.passed)state.dismissed.add(id);state.passed.clear();return;
   case 'web_swipe':{
    const p=people.find(p=>p.id===a.target);
    if(!p||!state.available(p))throw Error('Profile unavailable.');
    if(!a.decision){state.passed.add(p.id);return null}
    reviewWallet(false,true);
    state.seen.add(p.id);
    return state.likes.has(p.id)?thread(p,[],0):null;
   }
   case 'send_date_invitation':{
    if(state.plans.some(d=>d.match_id===a.match_key&&['accepted','pending'].includes(d.status)&&Date.parse(d.meeting_at)>Date.now()))throw Error('You already have a date or invitation.');
    state.plans.unshift({id:crypto.randomUUID(),match_id:a.match_key,proposer:me.id,inviter_pays:a.paying,meeting_place:a.place,meeting_at:a.meeting_time,restaurant:a.restaurant_name,status:'pending',created_at:at(0)});return;
   }
   case 'respond_meetup':state.plans.find(d=>d.id===a.meetup_key).status=a.new_status;return;
   case 'blocked_people':return people.filter(p=>state.blocked.has(p.id));
   case 'unblock_person':state.blocked.delete(a.target_id);state.seen.delete(a.target_id);return;
   case 'block_person':state.blocked.add(a.target_id);state.threads=state.threads.filter(t=>t.person.id!==a.target_id);break;
   case 'remove_match':{
    const id=a.match_to_remove,person=state.threads.find(t=>t.id===id)?.person;
    if(!person)break;
    state.seen.delete(person.id);state.likes.delete(person.id);state.passed.delete(person.id);
    state.plans=state.plans.filter(d=>d.match_id!==id);
    state.threads=state.threads.filter(t=>t.id!==id);break;
   }
   case 'report_person':return;
   default:throw Error('Unavailable in this fictional session.');
  }
  state.plans=state.plans.filter(d=>state.threads.some(t=>t.id===d.match_id));
 };
 if(saved?.profile?.id===account.id&&Array.isArray(saved.threads)&&Array.isArray(saved.plans)){
  state.me=saved.profile;
  const roster=new Set(people.map(p=>p.id));
  // Only retire the original seeded conversation, preserving later reviewer decisions.
  const presetAnna=saved.threads.find(t=>t.person?.id==='sample-5'&&t.rows?.[0]?.body==='I have to work late, sorry!');
  state.threads=saved.threads.filter(t=>t!==presetAnna&&roster.has(t.person?.id));
  const activeChats=new Set(state.threads.map(t=>t.id));
  state.plans=saved.plans.filter(d=>activeChats.has(d.match_id));
  for(const key of ['blocked','seen','passed','dismissed'])state[key]=new Set((Array.isArray(saved[key])?saved[key]:[]).filter(id=>roster.has(id)));
  if(presetAnna)state.seen.delete(presetAnna.person.id);
  state.plus=!!saved.plus;state.used=Number(saved.used)||0;state.likeReset=Number(saved.likeReset)||0;
 }
 review=state;user=account;profile=state.me;draft=structuredClone(profile);saveReviewTab();editing=false;signupOpen=false;page='discover';checkoutReady=false;likesShown=20;
 pendingTab('discover');
 void refreshAlerts();
 const sequence=navSequence;
 await loadCandidates();
 if(sequence===navSequence&&page==='discover')render();
}

function swissCards(profile,f){
 if(profile.country!=='Switzerland')return [];
 const towns={"Zürich":[47.36667,8.55],"Geneva":[46.20222,6.14569],"Basel":[47.55839,7.57327],"Lausanne":[46.516,6.63282],"Bern":[46.94809,7.44744],"Winterthur":[47.50564,8.72413],"Luzern":[47.05048,8.30635],"Sankt Gallen":[47.42391,9.37477],"Lugano":[46.01008,8.96004],"Biel/Bienne":[47.13713,7.24608],"Thun":[46.75118,7.62166],"Bellinzona":[46.19278,9.01703],"Köniz":[46.92436,7.41457],"Fribourg":[46.80237,7.15128],"La Chaux-de-Fonds":[47.09993,6.82586],"Schaffhausen":[47.69732,8.63493],"Chur":[46.84986,9.53287],"Rapperswil":[47.22557,8.82228],"Uster":[47.34713,8.72091],"Sitten":[46.22739,7.35559],"Neuchâtel":[46.99179,6.931],"Emmen":[47.07819,8.27331],"Zug":[47.17242,8.51745],"Yverdon-les-Bains":[46.77852,6.64115],"Vernier":[46.21702,6.08497],"Montreux":[46.43301,6.91143],"Frauenfeld":[47.55776,8.89893],"Kriens":[47.0311,8.28547],"Wetzikon":[47.3264,8.79779],"Wil":[47.46152,9.04552],"Bulle":[46.61797,7.0569],"Horgen":[47.25983,8.59778],"Kreuzlingen":[47.65051,9.17504],"Opfikon":[47.43169,8.57588],"Aarau":[47.39254,8.04422],"Renens":[46.53989,6.5881],"Dietikon":[47.40165,8.40015],"Baar":[47.19625,8.52954],"Bülach":[47.52197,8.54049],"Riehen":[47.57884,7.64683],"Vevey":[46.46299,6.84345],"Dübendorf":[47.39724,8.61872],"Meyrin":[46.23424,6.08025],"Carouge":[46.18096,6.13921],"Baden":[47.47333,8.30592],"Reinach, Basel-Landschaft":[47.49702,7.59172],"Olten":[47.34999,7.90329],"Martigny-Ville":[46.10276,7.07245],"Wettingen":[47.46606,8.32663],"Allschwil":[47.55074,7.53599],"Monthey":[46.25451,6.95406],"Jona":[47.22983,8.83884],"Onex":[46.18396,6.10237],"Gossau, Saint Gallen":[47.41551,9.25482],"Muttenz":[47.52271,7.64511],"Nyon":[46.38318,6.23955],"Sierre":[46.29192,7.53559],"Solothurn":[47.20791,7.53714],"Cham":[47.18213,8.46358],"Burgdorf":[47.05901,7.62786],"Kloten":[47.45152,8.58491],"Pully":[46.51027,6.66183],"Stadt Winterthur (Kreis 1)":[47.49494,8.71954],"Littau":[47.05,8.26274],"Grenchen":[47.1921,7.39586],"Einsiedeln":[47.12849,8.74735],"Locarno":[46.17086,8.79953],"Herisau":[47.38615,9.27916],"Steffisburg":[46.77807,7.63249],"Morges":[46.51127,6.49854],"Seen (Kreis 3)":[47.47646,8.76996],"Adliswil":[47.30997,8.52462],"Schwyz":[47.02076,8.65414],"Mendrisio":[45.87019,8.9816],"Pratteln":[47.52071,7.69356],"Arbon":[47.51667,9.43333],"Freienbach":[47.20534,8.75842],"Meilen":[47.27232,8.64617],"Langenthal":[47.21526,7.79607],"Binningen":[47.54021,7.56932],"Wohlen, Aargau":[47.35066,8.27517],"Thalwil":[47.29175,8.56351],"Wädenswil":[47.22683,8.6687],"Küssnacht":[47.08557,8.44206],"Thônex":[46.18815,6.19904],"Muri, Bern":[46.93122,7.48658],"Uzwil":[47.43653,9.13422],"Liestal":[47.48455,7.73446],"Schlieren":[47.39668,8.44763],"Delémont":[47.36493,7.34453],"Wülflingen (Kreis 6)":[47.51036,8.68333],"Spiez":[46.68473,7.69111],"Glarus":[47.04057,9.06804],"Horw":[47.01692,8.30956],"Affoltern am Albis":[47.27743,8.45128],"Pfäffikon, Zurich":[47.36453,8.79202],"Spreitenbach":[47.42285,8.36792],"Wallisellen":[47.41499,8.59672],"Zofingen":[47.28779,7.94586],"Münchenstein":[47.51848,7.60966],"Ittigen":[46.97434,7.48281],"Küsnacht":[47.31805,8.58401],"Ebikon":[47.07937,8.34041],"Versoix":[46.28382,6.16214],"Amriswil":[47.54699,9.29586],"Brugg":[47.48096,8.20869],"Hinwil":[47.29426,8.84393],"Worb":[46.92984,7.56306],"Lyss":[47.0741,7.30655],"Münsingen":[46.87298,7.561],"Davos":[46.80429,9.83723],"Rheinfelden":[47.55437,7.79403],"Gland":[46.42082,6.2701],"Altstätten":[47.37766,9.54746],"Lenzburg":[47.38853,8.17503],"Plan-les-Ouates":[46.16789,6.11664],"Prilly":[46.53698,6.60456],"La Tour-de-Peilz":[46.45312,6.85856],"Chêne-Bougeries":[46.19843,6.18642],"Rotkreuz":[47.14283,8.4314],"Buchs, Saint Gallen":[47.16743,9.47794],"Oftringen":[47.31382,7.92533],"Sarnen":[46.89611,8.24531],"Ecublens":[46.52899,6.56261],"Birsfelden":[47.5529,7.62322],"Crans-Montana":[46.31316,7.47914],"Le Locle":[47.05619,6.74913],"Richterswil":[47.20622,8.69686],"Oberwil":[47.51407,7.55786],"Aesch, Basel-Landschaft":[47.47104,7.5973],"Aigle":[46.3181,6.96457],"Villars-sur-Glâne":[46.79054,7.11717],"Neuhausen":[47.68579,8.61474],"Sursee":[47.17088,8.11113],"Payerne":[46.82192,6.93817],"Arth":[47.06337,8.52349],"Münchenbuchsee":[47.02175,7.45036],"Veyrier":[46.16699,6.18436],"Le Grand-Saconnex":[46.23188,6.12091],"Bernex":[46.1765,6.07544],"Flawil":[47.41301,9.18324],"Therwil":[47.49941,7.55669],"Rüti":[47.25603,8.85552],"Weinfelden":[47.56667,9.1],"Altdorf":[46.88042,8.64441],"Möhlin":[47.55915,7.84329],"Suhr":[47.37172,8.07967],"Belp":[46.89129,7.49825],"Arlesheim":[47.49412,7.61979],"Zuchwil":[47.20173,7.56649],"Hombrechtikon":[47.25298,8.77212],"Urdorf":[47.38507,8.42581],"Gstaad":[46.47215,7.28685],"Eschenbach":[47.23981,8.92156],"Wohlen, Bern":[46.97118,7.35685],"Zollikofen":[46.99905,7.45809],"Goldach":[47.47401,9.46711],"Hünenberg":[47.17536,8.42497],"Rorschach":[47.478,9.4903],"Romanshorn":[47.56586,9.37869],"Landquart":[46.95,9.56667],"Egg":[47.29976,8.69032],"Conthey":[46.2237,7.30283],"Langnau":[46.93936,7.78738],"Lutry":[46.50241,6.68647],"Lachen":[47.19224,8.85324],"Wittenbach":[47.46108,9.38601],"Steinhausen":[47.1951,8.48581],"Stans":[46.95805,8.36609],"Hochdorf":[47.16841,8.29179],"Kirchberg, Saint Gallen":[47.41159,9.0402],"Wattwil":[47.29955,9.08657],"Chiasso":[45.83203,9.03119],"Obersiggenthal":[47.4875,8.29652],"Unterägeri":[47.13645,8.5853],"Ingenbohl":[46.9988,8.61529],"Chêne-Bourg":[46.19534,6.19406],"Neuenhof":[47.44985,8.32682],"Männedorf":[47.25686,8.69893],"Visp":[46.2937,7.88149],"Biberist":[47.18009,7.56246],"Reinach, Aargau":[47.25732,8.18091],"Willisau":[47.12183,7.99418],"Giubiasco":[46.17246,9.00793],"Schübelbach":[47.17326,8.92811],"Moutier":[47.27818,7.36951],"Epalinges":[46.54896,6.66831],"Oberriet":[47.32088,9.56808],"Marly":[46.77611,7.16459],"Aadorf":[47.49204,8.90099],"Oberentfelden":[47.35639,8.04594],"Naters":[46.32536,7.98912],"Regensdorf":[47.4341,8.46874],"Rothrist":[47.30508,7.89196],"Bussigny":[46.5511,6.55597],"Lengnau":[47.18155,7.36814],"Pfäffikon, Schwyz":[47.20109,8.77816],"Düdingen":[46.84916,7.1915],"Siebnen":[47.17449,8.89781],"Embrach":[47.50561,8.59406],"Bassersdorf":[47.44342,8.62851],"Langnau am Albis":[47.28885,8.5411],"Wollerau":[47.19478,8.71903],"Igis":[46.94531,9.57218],"Aarburg":[47.32067,7.89986],"Domat":[46.83483,9.45075],"Nidau":[47.12545,7.24033],"Windisch":[47.47899,8.21842],"Porrentruy":[47.41728,7.07573],"Au, Saint Gallen":[47.43093,9.63448],"Frutigen":[46.58723,7.64945],"Ollon":[46.29524,6.99314],"Minusio":[46.17769,8.81473],"Zermatt":[46.01998,7.74863],"Bagnes":[46.08333,7.21667],"Saanen":[46.48945,7.26003],"Cologny":[46.21672,6.18041],"Crissier":[46.54586,6.57567],"Buchs, Aargau":[47.39358,8.08233],"Gränichen":[47.3593,8.10243],"Bremgarten":[47.35109,8.34214],"Meggen":[47.04691,8.37467],"Kilchberg":[47.32438,8.54548],"Sirnach":[47.46222,8.99763],"Muri, Aargau":[47.27428,8.33854],"Dornach":[47.48038,7.61644],"Thal":[47.46677,9.56643],"Ruswil":[47.08425,8.12645],"Grabs":[47.18248,9.44395],"Untersiggenthal":[47.50213,8.25554],"Trimbach":[47.36561,7.8868],"Malters":[47.03628,8.18193],"Frenkendorf":[47.50686,7.71648],"Dietlikon / Dietlikon (Dorf)":[47.41827,8.6188],"Sargans":[47.04896,9.44103],"Derendingen":[47.1985,7.58844],"Bolligen":[46.9751,7.49697],"Losone":[46.16866,8.75928],"Neuenkirch":[47.09989,8.20416],"Bex":[46.24965,7.0098],"Collombey":[46.27385,6.94789],"Fully":[46.13851,7.11468],"Bottmingen":[47.52343,7.57211],"Biasca":[46.35972,8.96965],"Sissach":[47.46408,7.80888],"Balsthal":[47.31613,7.69318],"Zollikon":[47.34019,8.57407],"Oberengstringen":[47.40841,8.46515],"Murten/Morat":[46.92827,7.11715],"Massagno":[46.01257,8.94354],"Echallens":[46.6413,6.63317],"Stäfa":[47.24254,8.72342],"Les Avanchets":[46.22168,6.10814],"Peseux":[46.98704,6.88903],"Gelterkinden":[47.46497,7.85174],"Teufen":[47.3908,9.38644],"Uetendorf":[46.77392,7.57251],"Appenzell":[47.33103,9.40996],"Münchwilen":[47.47719,8.99677],"Laufen":[47.42193,7.49946],"Oberuzwil":[47.43076,9.12724],"Adligenswil":[47.06521,8.36124],"Savièse":[46.25115,7.34558],"Uznach":[47.22421,8.98263],"Buochs":[46.97398,8.42279],"Herzogenbuchsee":[47.18795,7.7062],"Heimberg":[46.79482,7.60433],"Würenlos":[47.44205,8.36261],"Villmergen":[47.35009,8.24762],"Chavannes":[46.53005,6.57068],"Hergiswil":[46.98429,8.30944],"Menziken":[47.23965,8.18996],"Basse-Nendaz":[46.18993,7.31209],"Diepoldsau":[47.386,9.65558],"Sankt Margrethen":[47.45253,9.63741],"Buchrain":[47.09625,8.34729],"Kirchberg, Bern":[47.08538,7.58288],"Goldau":[47.04761,8.54616],"Altendorf":[47.18994,8.83823],"Romont":[46.69652,6.91898],"Le Mont-sur-Lausanne":[46.55815,6.63145],"Urtenen":[47.02667,7.50081],"Blonay":[46.46778,6.89615],"Küttigen":[47.41484,8.04979],"Saint-Imier":[47.15284,6.99692],"Alpnach":[46.94227,8.2718],"Kerns":[46.90121,8.27514],"Sumiswald":[47.02747,7.74526],"Unterseen":[46.6853,7.84722],"Rümlang":[47.45041,8.52993],"Orbe":[46.72504,6.53069],"Châtel-Saint-Denis":[46.52691,6.90083],"Ascona":[46.15451,8.77327],"Interlaken":[46.68387,7.86638],"Bad Ragaz":[47.00601,9.50266],"Estavayer-le-Lac":[46.84876,6.8465],"Greifensee":[47.36717,8.68115],"Herrliberg":[47.29064,8.61464],"Walenstadt":[47.12411,9.31194],"Brig":[46.31667,7.98333],"Ettingen":[47.48225,7.54654],"St. Moritz":[46.49937,9.84327],"Oetwil":[47.27049,8.72023],"Flamatt":[46.88994,7.32204],"Lausen":[47.47139,7.7603],"Boudry":[46.94991,6.83757],"Gerlafingen":[47.17087,7.57249],"Schattdorf":[46.8655,8.65465],"Ebnat-Kappel":[47.26195,9.12473],"Flums":[47.09058,9.34301],"Au, Zurich":[47.24185,8.64406],"Bettlach":[47.20062,7.42405],"Birmensdorf":[47.35515,8.44256],"Sennwald":[47.26063,9.50268],"Schönenwerd":[47.3691,8.00167],"Préverenges":[46.51854,6.52682],"Wangen, Solothurn":[47.34365,7.86982],"Dielsdorf":[47.48146,8.4585],"Rüschlikon":[47.30688,8.55135],"Meiringen":[46.72709,8.1872],"Huttwil":[47.11502,7.86209],"Vechigen":[46.94616,7.56065],"Oensingen":[47.28764,7.71612],"Frick":[47.51169,8.02471],"Konolfingen":[46.87909,7.62013],"Bubendorf":[47.44586,7.73759],"Berikon":[47.35155,8.37232],"Ehrendingen":[47.5025,8.34729],"Erlenbach":[47.30298,8.59743],"Sachseln":[46.86718,8.23344],"Bronschhofen":[47.47835,9.03454],"Stansstad":[46.9768,8.33553],"Saint-Prex":[46.47963,6.45992],"Kerzers":[46.97586,7.1957],"Füllinsdorf":[47.50688,7.73129],"Rolle":[46.4582,6.33499],"Zumikon":[47.33158,8.62271],"Oberrieden":[47.27444,8.57838],"Cortaillod":[46.94306,6.8444],"Seon":[47.34848,8.16072],"Sevelen":[47.12213,9.48601],"Villeneuve":[46.39869,6.92654],"Strengelbach":[47.27917,7.92895],"Bad Zurzach":[47.58764,8.29365],"Moudon":[46.66758,6.79781],"Sigriswil":[46.71656,7.71335],"Hägendorf":[47.33497,7.84133],"Morbio Inferiore":[45.84915,9.01907],"Gossau, Zurich":[47.3051,8.75831],"Le Landeron":[47.05702,7.07052],"Riviera":[46.13085,8.71715],"Zuzwil":[47.47452,9.11196],"Ennetbürgen":[46.98423,8.41003],"Mellingen":[47.41903,8.27331],"Sainte-Croix":[46.82203,6.50283],"Feusisberg":[47.18707,8.74724],"Triengen":[47.23573,8.07652],"Zollikerberg":[47.3451,8.60088],"Tramelan":[47.22298,7.10287],"Engelberg":[46.82107,8.40133],"Schwerzenbach":[47.38213,8.65727],"Egnach":[47.54268,9.38048],"Aarwangen":[47.23845,7.76854],"Rebstein":[47.39812,9.58503],"Vétroz":[46.22171,7.27858],"Rupperswil":[47.40131,8.12877],"Thayngen":[47.74717,8.70724],"Gebenstorf":[47.48136,8.23949],"Marin-Epagnier":[47.01017,6.99941],"Le Chenit":[46.60688,6.23062],"Kölliken":[47.33337,8.02237],"Wängi":[47.49654,8.95325],"Wolhusen":[47.05983,8.07389],"Klosters Serneus":[46.88918,9.83826],"Schmitten":[46.8575,7.25031],"Obfelden":[47.26413,8.4215],"Lützelflüh":[47.00757,7.69165],"Jegenstorf":[47.04802,7.50787],"Niederlenz":[47.40079,8.1764],"Balgach":[47.40556,9.60702],"Oberrohrdorf":[47.41833,8.31983],"Heiden":[47.44255,9.53293],"Bürglen, Uri":[46.87565,8.66539],"Speicher":[47.4109,9.44335],"Näfels":[47.09775,9.06361],"Gordola":[46.18256,8.86657],"Seuzach Dorf":[47.5356,8.73209],"Cheseaux":[46.58624,6.60587],"Reiden":[47.24719,7.97135],"Stabio":[45.84846,8.93642],"Aarberg":[47.04439,7.27578],"Root":[47.11458,8.39021],"Birr":[47.43432,8.20891],"Menzingen":[47.17764,8.59215],"Erstfeld":[46.81885,8.65052],"Troistorrents":[46.2289,6.91589],"Brügg":[47.1237,7.27887],"Bevaix":[46.92958,6.8147],"Weggis":[47.03208,8.43219],"Niederbipp":[47.27175,7.69583],"Niedergösgen":[47.37157,7.98837],"Wichtrach":[46.8501,7.57748],"Hilterfingen":[46.73521,7.66185],"Kaltbrunn":[47.21367,9.0259],"Degersheim":[47.37429,9.20019],"Rudolfstetten":[47.37101,8.38083],"Fehraltorf":[47.38775,8.75149],"Sempach":[47.13577,8.19149],"Lostorf":[47.38372,7.94655],"Würenlingen":[47.53356,8.25666],"Brittnau":[47.25954,7.94689],"Feldmeilen":[47.27873,8.62165],"Grindelwald":[46.62396,8.03601],"Schüpfheim":[46.95161,8.01723],"Saint-Maurice":[46.21826,7.0032],"Brüttisellen":[47.42173,8.63263],"La Tour-de-Trême":[46.61061,7.06496],"Fleurier":[46.90224,6.58253],"Geroldswil":[47.42213,8.41085],"Matten":[46.67833,7.86889],"Bellevue":[46.25739,6.15475],"Roggwil, Bern":[47.24119,7.82141],"Niederurnen":[47.12598,9.05428],"Caslano":[45.97364,8.87739],"Agno":[45.99863,8.9003],"Kehrsatz":[46.91035,7.47096],"Laufenburg":[47.55985,8.06225],"Niederglatt":[47.49066,8.49987],"Utzenstorf":[47.13248,7.55355],"Sins":[47.19296,8.39384],"Kaiseraugst":[47.53966,7.72605],"Oberglatt":[47.47576,8.51896],"Giswil":[46.83333,8.18065],"Muotathal":[46.97676,8.76499],"Adelboden":[46.49142,7.56031],"Langendorf":[47.21974,7.51469],"Ibach":[47.01105,8.64538],"Dättwil":[47.45506,8.28474],"Lens":[46.28298,7.44976],"Mörschwil":[47.47097,9.42278],"La Neuveville":[47.06592,7.09717],"Saxon":[46.14937,7.17514],"Balerna":[45.84638,9.00724],"Savigny":[46.53844,6.73222],"Magden":[47.52868,7.81128],"Uetikon":[47.26441,8.67925],"Poschiavo":[46.32441,10.05823],"Eschlikon":[47.46361,8.96381],"Confignon":[46.17341,6.08437],"Muhen":[47.33578,8.05536],"Tägerwilen":[47.65698,9.13999],"Schänis":[47.15995,9.04549],"Bütschwil":[47.36022,9.07213],"Leuk":[46.31736,7.63412],"Tavannes":[47.22079,7.19759],"Sulgen":[47.53967,9.18585],"Pieterlen":[47.17501,7.33791],"Schöftland":[47.3059,8.05119],"Schmerikon":[47.22538,8.94836],"Bassecourt":[47.33808,7.24373],"Dagmersellen":[47.21405,7.98519],"Rheineck":[47.4663,9.59028],"Vouvry":[46.33746,6.8895],"Entlebuch":[46.99559,8.06354],"Luterbach":[47.21426,7.58463],"Seengen":[47.32503,8.20724],"Uitikon":[47.36911,8.45699],"Elgg":[47.49715,8.86523],"Walchwil":[47.10169,8.51693],"Hausen am Albis / Hausen (Dorf)":[47.24496,8.53299],"Schüpfen":[47.03661,7.37723],"Ayent":[46.28249,7.41028],"Breitenbach":[47.40668,7.54554],"Gachnang":[47.53935,8.85311],"Rafz":[47.60438,8.54305],"Schötz":[47.16896,7.9887],"Steckborn":[47.66667,8.98333],"Oberkirch":[47.15642,8.11567],"Stein am Rhein":[47.65933,8.85964],"Jonschwil":[47.42402,9.08689],"Beringen":[47.69763,8.57431],"Safenwil":[47.32163,7.98254],"Escholzmatt":[46.9135,7.93426],"Schindellegi":[47.1746,8.71345],"Prangins":[46.39518,6.2496],"Samstagern":[47.19167,8.68196],"Randogne":[46.30952,7.50058],"Hermiswil":[46.83125,7.47775],"Bürglen, Thurgau":[47.54921,9.1495],"Waldkirch":[47.46859,9.28665],"Dottikon":[47.38437,8.23981],"Romanel-sur-Lausanne":[46.56403,6.60538],"Bösingen":[46.89229,7.2277],"Turbenthal":[47.43633,8.84629],"Gipf-Oberfrick":[47.49875,8.00497],"Unterkulm":[47.30998,8.11371],"Vallorbe":[46.71256,6.37894],"Brienz":[46.7545,8.03847],"Saint-Blaise":[47.01511,6.98832],"Courroux":[47.36069,7.37371],"Klingnau":[47.58361,8.2488],"Leysin":[46.34183,7.01151],"Wald":[47.27595,8.91405],"Erlen":[47.54814,9.23415],"Satigny":[46.21462,6.03553],"Beckenried":[46.96653,8.47575],"Murgenthal":[47.27145,7.83935],"Steinen":[47.04975,8.61214],"Tann":[47.26898,8.85024],"Château-d'Oex":[46.47455,7.13155],"Mollis":[47.08878,9.07242],"Givisiez":[46.81201,7.12639],"Zizers":[46.93575,9.56491],"Belmont-sur-Lausanne":[46.51891,6.67636],"Bachenbülach":[47.50317,8.54556],"Turgi":[47.49201,8.25412],"Gams":[47.20429,9.44172],"Illnau":[47.4113,8.72125],"Berg":[47.57879,9.16635],"Grosswangen":[47.1331,8.05041],"Mosnang":[47.36252,9.04296],"Egerkingen":[47.31957,7.78424],"Seedorf, Bern":[47.03445,7.31249],"Nottwil":[47.13469,8.13774],"Oberburg":[47.03665,7.62745],"Selzach":[47.20531,7.45521],"Netstal":[47.06337,9.05734],"Buttisholz":[47.11442,8.09425],"Stettlen":[46.95835,7.52508],"Hausen":[47.46396,8.20988],"Reichenburg":[47.17097,8.97704],"Beromünster":[47.20612,8.19265],"Obermeilen":[47.26574,8.65567],"Oberdiessbach":[46.84117,7.6173],"Subingen":[47.19852,7.61949],"Rohr":[47.41029,7.95333],"Niederhasli":[47.48012,8.48576],"Chavornay":[46.70244,6.5694],"Hedingen":[47.29794,8.44833],"Tafers":[46.81483,7.21852],"Trimmis":[46.90075,9.5612],"Vandœuvres":[46.22179,6.20285],"Ins":[47.00584,7.10609],"Signau":[46.91944,7.72418],"Muralto":[46.17323,8.80219],"Zweisimmen":[46.55539,7.37302],"Couvet":[46.92525,6.6327],"Grossaffoltern":[47.06534,7.35689],"Cossonay":[46.61443,6.50631],"Wattenwil":[46.76973,7.50835],"Niederrohrdorf":[47.42409,8.30404],"Gommiswald":[47.23128,9.02355],"Mönchaltorf":[47.30958,8.72029],"Gais":[47.3615,9.45356],"Laupen":[46.90214,7.23973],"Chermignon-d'en Haut":[46.28844,7.47487],"Schafisheim":[47.37664,8.14263],"Avenches":[46.88004,7.04071],"Bätterkinden":[47.13164,7.53817],"Mühleberg":[46.95466,7.26102],"Grandson":[46.80946,6.646],"Orsières":[46.02903,7.14437],"Volketswil / Volketswil (Dorf)":[47.39016,8.69085],"Quarten":[47.107,9.24199],"Rickenbach bei Wil":[47.44856,9.04902],"Anières":[46.27673,6.22204],"Aubonne":[46.49514,6.39155],"Samedan":[46.53399,9.87276],"Lauperswil":[46.96564,7.74214],"Ennenda":[47.03363,9.07888],"Sementina":[46.18363,8.99162],"Unterengstringen":[47.41396,8.44761],"Tuggen":[47.20291,8.94896],"Niederhelfenschwil":[47.47487,9.18543],"Chalais":[46.26758,7.51145],"Chardonne":[46.47676,6.8268],"Bonaduz":[46.81103,9.39821],"Lauterbrunnen":[46.59307,7.90938],"Zunzgen":[47.44925,7.80789],"Menznau":[47.08364,8.03971],"Chamoson":[46.20275,7.22319],"Schenkon":[47.17765,8.13204],"Lenzerheide":[46.72215,9.55905],"Märstetten-Dorf":[47.59252,9.06851],"Glattfelden":[47.55871,8.50167],"Thusis":[46.69724,9.43938],"Eggiwil":[46.87575,7.79567],"Kirchlindach":[46.99965,7.41735],"Fischingen":[47.41422,8.96862],"Schwanden":[46.99541,9.0701],"Flims":[46.83705,9.28458],"Ringgenberg":[46.70114,7.89445],"Stein":[47.54403,7.95256],"Villars-sur-Ollon":[46.29832,7.05631],"Roggwil, Thurgau":[47.49981,9.3958],"Müllheim":[47.60195,9.00357],"Täuffelen":[47.0663,7.19883],"Orpund":[47.13891,7.30775],"Merenschwand":[47.25944,8.37633],"Saint-Aubin-Sauges":[46.89419,6.77251],"Birmenstorf":[47.46152,8.24816],"Münsterlingen":[47.63197,9.23271],"Meisterschwanden":[47.29489,8.22867],"Ermatingen":[47.67057,9.08573],"Maienfeld":[47.00472,9.53115],"Rubigen":[46.89868,7.5446],"Staufen":[47.38197,8.16681],"Schiers":[46.96973,9.6872],"Benken":[47.19942,9.00735],"Russikon":[47.39669,8.77515],"Wolfhausen":[47.25619,8.7991],"Yvonand":[46.80034,6.74249],"Rütihof":[47.43997,8.27116],"Matzingen":[47.51957,8.93365],"Puidoux":[46.50093,6.78249],"Novazzano":[45.84073,8.98236],"Lotzwil":[47.19135,7.79102],"Riva San Vitale":[45.90123,8.97167],"Attalens":[46.50555,6.85039],"Pfungen":[47.51394,8.6423],"Camorino":[46.16483,9.00547],"Domdidier":[46.86716,7.01337],"Sankt Niklaus":[46.17717,7.80349],"Krauchthal":[47.00964,7.5664],"Monte Carasso":[46.18649,8.99892],"Grimisuat":[46.25938,7.38408],"Rüderswil":[46.98374,7.72167],"Evilard":[47.15046,7.23895],"Sarmenstorf":[47.31109,8.2495],"Ilanz":[46.77413,9.20461],"Courrendlin":[47.33853,7.37243],"Nürensdorf":[47.44814,8.64908],"Unteriberg":[47.06258,8.8052],"Arosa":[46.77793,9.67621],"Ardon":[46.20951,7.26012],"Urnäsch":[47.31669,9.2795],"Wilderswil":[46.66369,7.86175],"Untervaz":[46.9275,9.53422],"Montana":[46.31338,7.48839],"Montagnola":[45.98323,8.91786],"Claro":[46.25763,9.02252],"Reconvilier":[47.23431,7.22239],"Neunkirch":[47.69012,8.49981],"Belfaux":[46.82171,7.10674],"Ballwil":[47.15371,8.32233],"Ebmatingen":[47.34987,8.64013],"Toffen":[46.86031,7.49216],"Horn":[47.49425,9.46246],"Lenk":[46.45826,7.44298],"Othmarsingen":[47.40125,8.21383],"Bonstetten":[47.31505,8.46836],"Erlinsbach":[47.39753,8.00797],"Founex":[46.33277,6.19243],"Udligenswil":[47.09005,8.40335],"Hölstein":[47.4229,7.77041],"Oberdorf":[47.39353,7.75169],"Courtételle":[47.34074,7.31827],"Silenen":[46.7891,8.67325],"Penthalaz":[46.61077,6.52519],"Nebikon":[47.19185,7.97769],"Wimmis":[46.67587,7.63972],"Bönigen":[46.68736,7.8935],"Hettlingen":[47.5461,8.70532],"Wiedlisbach":[47.25194,7.6461],"Riddes":[46.17276,7.2236],"Mogelsberg":[47.36222,9.13541],"Eggersriet":[47.44202,9.46901],"Pfeffingen":[47.45984,7.58975],"Saignelégier":[47.25619,6.99648],"Leytron":[46.1866,7.2078],"Wilchingen":[47.66745,8.46774],"Disentis":[46.70341,8.8509],"Waltenschwil":[47.33339,8.29791],"Lucens":[46.70854,6.83931],"Troinex":[46.16313,6.14745],"Scuol":[46.79671,10.29804],"Hägglingen":[47.38851,8.25285],"Geuensee":[47.1997,8.10689],"Hitzkirch":[47.22403,8.26425],"Feuerthalen":[47.69054,8.64357],"Inwil":[47.1253,8.34885],"Puplinge":[46.21043,6.23114],"Zwingen":[47.43825,7.53027],"Castel San Pietro":[45.86211,9.00843],"Broc":[46.60513,7.09891],"Gattikon":[47.28439,8.5483],"Kaisten":[47.5416,8.04337],"Deitingen":[47.21515,7.6188],"Affeltrangen":[47.52581,9.03307],"Ueberstorf":[46.86587,7.30998],"Chexbres":[46.48208,6.77805],"Coppet":[46.31682,6.19114],"Walzenhausen":[47.44867,9.60495],"Courgenay":[47.40483,7.12522],"Fällanden":[47.37169,8.63869],"Rothenthurm":[47.1042,8.67585],"Wynigen":[47.10586,7.66681],"Hohenrain":[47.18083,8.31802],"Felsberg":[46.84566,9.47588],"Wolfenschiessen":[46.90322,8.39423],"Cernier":[47.05878,6.9004],"Wolfwil":[47.26871,7.79652],"Obergösgen":[47.36538,7.95173],"Gontenschwil":[47.27166,8.14396],"Bubikon":[47.26698,8.8179],"Malans":[46.98096,9.57527],"Pfaffnau":[47.22772,7.89719],"Worben":[47.10279,7.29518],"Wigoltingen":[47.5977,9.03141],"Thierachern":[46.75319,7.57442],"Ottenbach":[47.28228,8.40432],"Grône":[46.25288,7.45947],"Diemtigen":[46.64928,7.56477],"Wangen, Zurich":[47.41182,8.64516],"Seftigen":[46.78765,7.53937],"Bilten":[47.14995,9.02551],"Riggisberg":[46.81028,7.48014],"Verbier":[46.1002,7.22651],"Hallau":[47.69648,8.45827],"Flüelen":[46.90478,8.62396],"Caux":[46.43241,6.93855],"Aeschi b. Spiez":[46.65848,7.6965],"Hindelbank":[47.0427,7.54143],"Madiswil":[47.16463,7.79858],"Sonnhalde":[47.45329,8.46091],"Gersau":[46.99419,8.525],"Koppigen":[47.13125,7.60525],"Weisslingen":[47.43063,8.76787],"Bas-Vully":[46.96194,7.11251],"Büron":[47.21192,8.0942],"Rüthi":[47.2948,9.53857],"Wangen an der Aare":[47.23208,7.65253],"Raron":[46.31196,7.80029],"Zell":[47.13673,7.92495],"Nunningen":[47.3941,7.61951],"Plaffeien":[46.74198,7.28666],"Saint-Léonard":[46.25152,7.41714],"Flühli":[46.88391,8.01558],"Benglen":[47.36077,8.63687],"Endingen":[47.53742,8.29036],"Rüeggisberg":[46.82216,7.4389],"Oberurnen":[47.11412,9.05866],"Gunzwil":[47.21072,8.17932],"Eiken":[47.53361,7.98801],"Lungern":[46.78578,8.15984],"Arzier":[46.45962,6.20813],"Malleray":[47.23839,7.27286],"Cressier":[47.04907,7.03455],"Werthenstein":[47.05578,8.10182],"Cadenazzo":[46.15172,8.94719],"Riaz":[46.64224,7.06183],"Altnau":[47.61052,9.2616],"Römerswil":[47.16881,8.24528],"Hildisrieden":[47.15068,8.22582],"Bottighofen":[47.63643,9.20882],"Oberlunkhofen":[47.31244,8.39242],"Lichtensteig":[47.32381,9.08758],"Canobbio":[46.03592,8.96605],"Pontresina":[46.4955,9.90126],"Büsserach":[47.39415,7.54117],"Alterswil":[46.79587,7.25877],"Sankt Antoni":[46.82207,7.26091],"Kollbrunn":[47.45793,8.78295],"Cevio":[46.31479,8.60332],"Pfyn":[47.59693,8.9542],"Vuadens":[46.61545,7.01732],"Gorgier":[46.90143,6.77985],"Brissago":[46.12013,8.71181],"Oberegg":[47.42531,9.55134],"Walkringen":[46.94856,7.6204],"Saint-Cergue":[46.4459,6.15737],"Sankt Gallenkappel":[47.24368,8.96438],"Meinier":[46.24706,6.23423],"Otelfingen":[47.46053,8.39141],"Acquarossa":[46.45473,8.94261],"Oberbuchsiten":[47.31334,7.76836],"Ormalingen":[47.46936,7.87248],"Ettiswil":[47.15031,8.01759],"Rorbas":[47.53092,8.57555],"Uerikon":[47.23672,8.7573],"Cully":[46.48892,6.72945],"Bioggio":[46.01357,8.91103],"Killwangen":[47.43223,8.35097],"Rehetobel":[47.42611,9.483],"Grellingen":[47.44231,7.58906],"Biglen":[46.92629,7.62508],"Avully":[46.17005,6.00459],"Weiningen":[47.42022,8.43644],"Röschenz":[47.42366,7.48024],"Itingen":[47.46651,7.78502],"Vicques":[47.35,7.41342],"Dallenwil":[46.9242,8.38785],"Andwil":[47.43855,9.27436],"Schinznach Dorf":[47.4465,8.14089],"Bévilard":[47.23711,7.28325],"La Sarraz":[46.65863,6.51077],"Künten":[47.38887,8.33045],"Martigny-Combe":[46.07817,7.05099],"Erlenbach im Simmental":[46.66021,7.55445],"Comano":[46.03635,8.95526],"Hasle":[46.97787,8.05326],"Schleitheim":[47.74818,8.48213],"Waldstatt":[47.35627,9.28345],"Knutwil":[47.19953,8.07315],"Vionnaz":[46.31101,6.90062],"Aesch, Zurich":[47.3297,8.6541],"Charmey":[46.61957,7.16486],"Corminboeuf":[46.81029,7.10535],"Corsier":[46.26297,6.22461],"Rüschegg":[46.77977,7.39167],"Alle":[47.42542,7.13018],"Pfaffhausen":[47.36476,8.62375],"Jonen":[47.2975,8.39282],"Dänikon":[47.44674,8.40648],"Sisseln":[47.55313,7.9917],"Uttigen":[46.79435,7.57789],"Laupersdorf":[47.3126,7.65465],"Teufenthal":[47.32896,8.11777],"Vordemwald":[47.27585,7.90114],"Dombresson":[47.07192,6.9592],"Wauwil":[47.18457,8.021],"Chézard-Saint-Martin":[47.06629,6.93332],"Chancy":[46.15003,5.97153],"Koblenz":[47.60972,8.2375],"Fontainemelon":[47.05495,6.8868],"Gruyères":[46.58338,7.08207],"Cazis":[46.7194,9.43271],"Diegten":[47.4138,7.81085],"Sorengo":[45.99766,8.93783],"Guggisberg":[46.76756,7.32946],"Eich":[47.15116,8.16695],"Trogen":[47.40782,9.46498],"Le Noirmont":[47.22464,6.95784],"Freienstein":[47.53307,8.58455],"Fraubrunnen":[47.0862,7.52727],"Vernayaz":[46.13667,7.03906],"Bühler":[47.37348,9.42507],"Saas-Fee":[46.10805,7.92741],"Wynau":[47.2557,7.81626],"Auw":[47.21082,8.36583],"Tagelswangen":[47.4307,8.67284],"Gunzgen":[47.31375,7.83102],"Binz":[47.35635,8.62657],"Saillon":[46.17035,7.18771],"Sattel":[47.08246,8.63565],"Cadro":[46.04595,8.98725],"Schwarzenberg":[47.01705,8.17261],"Melide":[45.95455,8.94725],"Riedholz":[47.23158,7.56829],"Grolley":[46.8336,7.07116],"Henggart":[47.56272,8.68215],"Arch":[47.16533,7.43139],"Marsens":[46.65644,7.05948],"Heimiswil":[47.06755,7.66665],"Marthalen":[47.62913,8.65326],"Giffers":[46.7623,7.20845],"Grüt":[47.31151,8.78339],"Nänikon":[47.36975,8.68894],"Airolo":[46.52855,8.61189],"Evolène":[46.11422,7.49407],"Cornaux":[47.0396,7.01872],"Amden":[47.14888,9.14233],"Chippis":[46.2802,7.53962],"Brütten":[47.47318,8.67569],"Auvernier":[46.97545,6.87903],"Kallnach":[47.02032,7.23545],"Magadino":[46.14892,8.8561],"Arisdorf":[47.51323,7.76515],"Zäziwil":[46.90196,7.66185],"Tesserete":[46.06813,8.96501],"Trubschachen":[46.92228,7.8452],"Lodrino":[46.30016,8.97986],"Fulenbach":[47.27103,7.83136],"Wagenhausen":[47.66003,8.84782],"Ligornetto":[45.86161,8.95166],"Cugy":[46.81479,6.88888],"Seedorf, Uri":[46.88199,8.61611],"Froideville":[46.60123,6.68085],"Schwellbrunn":[47.35255,9.24894],"Attinghausen":[46.86255,8.63036],"Faido":[46.477,8.80125],"Reigoldswil":[47.39824,7.68718],"Eschenz":[47.64793,8.87472],"Courfaivre":[47.33461,7.28186],"Ersigen":[47.09368,7.59507],"Trub":[46.94168,7.87996],"Corgémont":[47.19457,7.14517],"Genolier":[46.43537,6.21809],"Buchholterberg":[46.81351,7.67463],"Vitznau":[47.01014,8.4842],"Brislach":[47.41763,7.5434],"Uttwil":[47.5844,9.34101],"Bäch":[47.20388,8.73224],"Lütisburg":[47.39451,9.08312],"Villnachern":[47.47098,8.15975],"Dachsen":[47.66515,8.6179],"Montagny":[46.79289,6.61222],"Melchnau":[47.18213,7.85128],"Les Geneveys-sur-Coffrane":[47.01528,6.8513],"Gimel":[46.50945,6.30736],"Krummenau":[47.24755,9.17064],"Boltigen":[46.62847,7.39054],"Hochfelden":[47.52262,8.51564],"Visperterminen":[46.25899,7.90192],"Oberbipp":[47.2607,7.66359],"Steinmaur":[47.4971,8.45216],"Boniswil":[47.31725,8.18963],"Neerach":[47.51096,8.47099],"Bière":[46.53761,6.33362],"Leukerbad":[46.37943,7.62687],"Mumpf":[47.54563,7.92123],"Jongny":[46.47883,6.84114],"Vex":[46.21239,7.39826],"Niederbüren":[47.46547,9.20568],"Eriswil":[47.07816,7.85149],"Bowil":[46.89304,7.69757],"Seltisberg":[47.46249,7.72039],"Gockhausen":[47.38098,8.59978],"Homburg":[47.63469,9.00756],"Gonten":[47.32725,9.34705],"La Roche":[46.6962,7.13721],"Weesen":[47.13447,9.09644],"Egliswil":[47.34922,8.18553],"Elsau-Räterschen":[47.50238,8.79874],"Luthern":[47.05753,7.91692],"Attiswil":[47.24673,7.61353],"Wila":[47.41928,8.84524],"Rohrbach":[47.13521,7.81334],"Gampel":[46.31599,7.7421],"Wahlen":[47.40226,7.51511],"Villigen":[47.52682,8.21486],"Hüttwilen":[47.60674,8.87343],"Lyssach":[47.06445,7.58228],"Veltheim":[47.43796,8.14722],"Altishofen":[47.19916,7.96964],"Grächen":[46.19529,7.83745],"Jussy":[46.2359,6.26701],"Sankt Stephan":[46.50827,7.39559],"Paudex":[46.50548,6.66819],"Cadempino":[46.03672,8.93403],"Treyvaux":[46.72796,7.13769],"Breíl":[46.76986,9.06036],"Péry":[47.19398,7.24913],"Rodersdorf":[47.48082,7.45767],"Güttingen":[47.60349,9.28742],"Müntschemier":[46.99548,7.14626],"Hérémence":[46.18032,7.40477],"Dardagny":[46.19564,5.99497],"Andelfingen":[47.59447,8.67826],"Court":[47.23956,7.33655],"Schinznach Bad":[47.44992,8.16833],"Sâles":[46.63473,6.97336],"Avry-sur-Matran":[46.78753,7.06735],"Begnins":[46.44152,6.24762],"Seeberg":[47.15585,7.66567],"Hadlikon":[47.2875,8.85719],"Oberhelfenschwil":[47.35673,9.11076],"Ramsen":[47.70797,8.80949],"Perroy":[46.4669,6.35349],"Linden":[46.8469,7.67831],"Schönenbuch":[47.53853,7.50572],"Bäretswil":[47.33709,8.85645],"Aristau":[47.28692,8.36356],"Bellmund":[47.10852,7.24608],"Ferenbalm":[46.9488,7.21124],"Boncourt":[47.49493,7.01297],"Uerkheim":[47.30353,8.0232],"Kleinlützel":[47.42518,7.41607],"Salmsach":[47.55433,9.37229],"Malvaglia":[46.40588,8.9819],"Fontenais":[47.40292,7.08108],"Leibstadt":[47.5879,8.17611],"Matzendorf":[47.30374,7.6282],"Frauenkappelen":[46.95425,7.33835],"Les Ponts-de-Martel":[46.99735,6.73059],"Schachen":[47.32419,8.47251],"Les Breuleux":[47.21099,7.00792],"Läufelfingen":[47.39457,7.85578],"Oberrüti":[47.16673,8.39441],"Mühlethurnen":[46.81345,7.50881],"Unterlunkhofen":[47.3212,8.38102],"Mesocco":[46.3939,9.23333],"Eichberg":[47.34374,9.5314],"Andermatt":[46.63565,8.59388],"Rhäzüns":[46.79891,9.39764],"Hochwald":[47.45389,7.64459],"Laax":[46.80452,9.25787],"Wyssachen":[47.07851,7.82922],"Sulz, Zurich":[47.53954,8.78887],"Trun":[46.74292,8.98716],"Grüsch":[46.97965,9.64639],"Celerina":[46.51217,9.85794],"Salgesch":[46.31155,7.5712],"Travers":[46.94018,6.67595],"Stalden":[46.23341,7.87273],"Emmetten":[46.95658,8.51467],"Dorf":[47.239,8.73567],"Praroman":[46.75145,7.17778],"Wildhaus":[47.20583,9.35402],"Flurlingen":[47.6839,8.62995],"Mühlehalde":[47.28306,8.53386],"Merlischachen":[47.0662,8.4054],"Wikon":[47.26339,7.96801],"Radelfingen":[47.02146,7.27178],"Häggenschwil":[47.49462,9.34487],"Sulz, Aargau":[47.53602,8.09628],"Churwalden":[46.78143,9.54377],"Liesberg":[47.40398,7.42787],"Zuoz":[46.60206,9.95965],"Palézieux":[46.54191,6.83989],"Sankt Peterzell":[47.31782,9.17599],"Varen":[46.3186,7.60743],"Esslingen":[47.28325,8.71038],"Cugnasco":[46.17473,8.91684],"Apples":[46.55237,6.42889],"Mauensee":[47.16703,8.06793],"Glovelier":[47.33534,7.20556],"Oron-la-Ville":[46.57094,6.82557],"Meinisberg":[47.15965,7.34801],"Champéry":[46.17543,6.86903],"Lumino":[46.2302,9.0642],"Bettingen":[47.57039,7.66425],"Beatenberg":[46.69896,7.79428],"Arzo":[45.87606,8.94103],"Dürrenäsch":[47.32094,8.15874],"Buttwil":[47.26828,8.31064],"Choulex":[46.22454,6.22799],"Orvin":[47.16068,7.21368],"Haag (Rheintal)":[47.20989,9.48931],"Welschenrohr":[47.28052,7.52664],"Thundorf":[47.54594,8.96358],"Les Brenets":[47.06774,6.70478],"Lavertezzo":[46.25893,8.83756],"Leuzigen":[47.17458,7.45775],"Courtelary":[47.17822,7.07236],"Tamins":[46.82964,9.40648],"Baltschieder":[46.30888,7.8657],"Charrat":[46.1249,7.13138],"Blumenstein":[46.7421,7.52136],"Luzein":[46.91957,9.7608],"Brusio":[46.25953,10.12385],"Ganterschwil":[47.38103,9.09239],"Seglingen":[47.57244,8.52093],"Uhwiesen":[47.67074,8.63542],"Melano":[45.92202,8.98435],"Jenaz":[46.92892,9.71275],"Meierskappel":[47.1247,8.44274],"Salvan":[46.1189,7.02078],"Tanay":[46.34503,6.83041],"Löhningen":[47.70121,8.55236],"Kandersteg":[46.49467,7.67326],"Gryon":[46.27377,7.05975],"Luchsingen":[46.9664,9.03715],"Muolen":[47.52102,9.32484],"Saas-Grund":[46.12281,7.93651],"Kriegstetten":[47.17449,7.59799],"Hofstetten":[47.47778,8.50646],"Rue":[46.61916,6.82225],"Erlach":[47.0422,7.09728],"Heitenried":[46.82762,7.29944],"Le Vaud":[46.47753,6.23603],"Les Bois":[47.17715,6.90498],"Aire-la-Ville":[46.19057,6.04287],"Oberschrot":[46.74126,7.28149],"Kleinandelfingen":[47.60058,8.68362],"Villaz-Saint-Pierre":[46.72074,6.95638],"Trélex":[46.41538,6.20813],"Waldenburg":[47.38333,7.75],"Wegenstetten":[47.49797,7.93141],"Linthal":[46.92127,8.99799],"Knonau":[47.2235,8.46197],"Grossacker/Opfikon":[47.42696,8.57886],"Kappelen":[47.06015,7.2686],"Pura":[45.98647,8.86877],"Trachselwald":[47.01699,7.73639],"Neudorf":[47.17699,8.20911],"Birchwil":[47.45431,8.63477],"Stetten":[47.74025,8.66298],"Cartigny":[46.17412,6.01982],"Wittnau":[47.48139,7.97577],"Gravesano":[46.04208,8.91832],"Mézières":[46.67958,6.9263],"Staffelbach":[47.28395,8.04208],"Rechthalten":[46.76766,7.24028],"Burgistein":[46.78464,7.49988],"Courgevaux":[46.90648,7.11215],"Zernez":[46.69862,10.09268],"Langenbruck":[47.34917,7.76802],"Stettfurt":[47.52588,8.95317],"Höri":[47.50799,8.51203],"Tegerfelden":[47.55809,8.28914],"Dürrenroth":[47.08953,7.7917],"Bäriswil":[47.01947,7.52709],"Dürnten":[47.27856,8.84156],"Langrickenbach":[47.59353,9.24727],"Bottens":[46.61596,6.66149],"Bauma":[47.36745,8.87905],"Turtmann":[46.30028,7.702],"Messen":[47.09155,7.44528],"Goldingen":[47.26477,8.96167],"Verscio":[46.18482,8.73224],"Vorderthal":[47.12172,8.90225],"Vals Platz":[46.61647,9.18025],"Ependes":[46.75368,7.14609],"Buus":[47.50635,7.86414],"Fiesch":[46.39981,8.13533],"Himmelried":[47.42136,7.59985],"Evionnaz":[46.18096,7.02232],"Bodio":[46.37808,8.90991],"Silvaplana":[46.4581,9.79514],"Wölflinswil":[47.4607,7.99835],"Scharans":[46.71814,9.45903],"Pampigny":[46.58093,6.42941],"Densbüren":[47.4526,8.0533],"Schwaderloch":[47.58541,8.14455],"Bavois":[46.68403,6.5671],"Haslen":[47.36931,9.36752],"Saint-Livres":[46.50794,6.38753],"Pailly":[46.70123,6.6754],"Därligen":[46.66175,7.80808],"Ballens":[46.55485,6.3731],"Saubraz":[46.51606,6.33018],"Grancy":[46.59214,6.46391],"Gottlieben":[47.6638,9.13371],"Mollens":[46.5776,6.3632],"Tiefencastel":[46.66014,9.57883],"Sottens":[46.65521,6.74197],"Bauen":[46.93559,8.57836],"Arvigo":[46.30211,9.113],"Buseno":[46.27381,9.10735],"Hinterrhein":[46.53333,9.2],"Cauco":[46.33541,9.12129],"Santa Maria in Calanca":[46.26285,9.14485],"Promontogno":[46.33939,9.55759],"La Punt Chamues-ch":[46.57887,9.92015],"Ostermundigen":[46.95694,7.49019],"St-Légier-La Chiésaz":[46.47227,6.87366],"L'Abbaye":[46.64966,6.31907],"Diessenhofen":[47.68908,8.74958],"Rottenschwil":[47.31375,8.36137],"Münchenwiler":[46.91334,7.12556],"Veyras":[46.30212,7.53619],"Känerkinden":[47.41188,7.83716],"Saint Saphorin":[46.47329,6.79601],"Cuarnens":[46.62545,6.43713],"Bünzen":[47.30977,8.32384],"Biberstein":[47.41641,8.08508],"Braggio":[46.30277,9.1238],"Saint-George":[46.51428,6.2598],"Berolle":[46.55798,6.33551],"Mauraz":[46.60558,6.42074],"Chavannes-le-Veyron":[46.607,6.45086],"La Chaux":[46.61714,6.47223],"Chevilly":[46.64272,6.47661],"Moiry":[46.64914,6.45335],"Ferreyres":[46.65804,6.4852],"Orny":[46.66758,6.52639],"Pompaples":[46.66699,6.50966],"Penthéréaz":[46.68171,6.6039],"Vuarrens":[46.68578,6.64793],"Rueyres":[46.69337,6.69213],"Tägertschi":[46.87548,7.58529],"Kirchleerau":[47.27579,8.06581],"Matran":[46.78593,7.09768],"Oberhof":[47.44874,8.00273],"Besenbüren":[47.31439,8.34586],"Tenniken":[47.43712,7.81149],"Gansingen":[47.5429,8.13516],"Vuisternens-devant-Romont":[46.65312,6.92958],"Wettswil":[47.33725,8.47527],"Oberkulm":[47.29908,8.12242],"Savosa":[46.01902,8.94236],"Aeugst am Albis":[47.26703,8.48539],"Pont-la-Ville":[46.69793,7.11094],"Servion":[46.57096,6.77835],"Chéserex":[46.39935,6.17524],"Hohentannen":[47.50862,9.225],"Valeyres-sous-Montagny":[46.79859,6.61094],"Bedigliora":[46.00252,8.84052],"Uebeschi":[46.73774,7.5558],"Kleinbösingen":[46.89404,7.20531],"Niedermuhlern":[46.85846,7.46663],"Cheseaux-Noréaz":[46.78184,6.67029],"Rochefort":[46.97768,6.80835],"Corcelles-le-Jorat":[46.60647,6.74273],"Rüegsau":[47.02483,7.67395],"Auswil":[47.13632,7.83226],"Rümligen":[46.82975,7.49542],"Donat":[46.62843,9.4297],"Surpierre":[46.74612,6.85929],"Oberhünigen":[46.88049,7.65696],"Les Clées":[46.7321,6.46266],"Busswil bei Melchnau":[47.18583,7.83194],"Walliswil bei Niederbipp":[47.23625,7.68991],"Rüti bei Lyssach":[47.05684,7.57679]};
function distance(a,b){
 if(a===b)return 0;
 if(!Object.hasOwn(towns,a)||!Object.hasOwn(towns,b))return Infinity;
 const [x,y]=towns[a],[u,v]=towns[b],r=Math.PI/180;
 return Math.sin((x-u)*r/2)**2+Math.cos(x*r)*Math.cos(u*r)*Math.sin((y-v)*r/2)**2
}

 const origin=profile.city;
 const profiles=[
 {
  "id": "sample-0",
  "name": "Mia",
  "city": "Zürich",
  "country": "Switzerland",
  "age": 27,
  "gender": "woman",
  "likes": [
   "Fresh pasta, espresso, tiramisu"
  ],
  "dislikes": [
   "Coriander"
  ],
  "pay": "pay"
 },
 {
  "id": "sample-1",
  "name": "Luca",
  "city": "Zug",
  "country": "Switzerland",
  "age": 31,
  "gender": "man",
  "likes": [
   "Wood-fired pizza, basil and lemonade"
  ],
  "dislikes": [
   "Olives"
  ],
  "pay": "any"
 },
 {
  "id": "sample-2",
  "name": "Noa",
  "city": "Winterthur",
  "country": "Switzerland",
  "age": 25,
  "gender": "nonbinary",
  "likes": [
   "Bao buns and jasmine tea"
  ],
  "dislikes": [
   "Liquorice"
  ],
  "pay": "notpay"
 },
 {
  "id": "sample-3",
  "name": "Elin",
  "city": "Schwyz",
  "country": "Switzerland",
  "age": 29,
  "gender": "woman",
  "likes": [
   "Älplermagronen and apple pie"
  ],
  "dislikes": [
   "Raw tomatoes"
  ],
  "pay": "any"
 },
 {
  "id": "sample-4",
  "name": "Mateo",
  "city": "Bern",
  "country": "Switzerland",
  "age": 33,
  "gender": "man",
  "likes": [
   "Homemade gnocchi and pesto"
  ],
  "dislikes": [
   "Chilli"
  ],
  "pay": "pay"
 },
 {
  "id": "sample-5",
  "name": "Anna",
  "city": "Luzern",
  "country": "Switzerland",
  "age": 26,
  "gender": "woman",
  "likes": [
   "Sourdough, mushroom risotto and pear juice"
  ],
  "dislikes": [
   "Coconut"
  ],
  "pay": "notpay"
 },
 {
  "id": "sample-6",
  "name": "Finn",
  "city": "Basel",
  "country": "Switzerland",
  "age": 35,
  "gender": "man",
  "likes": [
   "Sunday brunch, shakshuka and flat whites"
  ],
  "dislikes": [
   "Anise"
  ],
  "pay": "any"
 },
 {
  "id": "sample-7",
  "name": "Lou",
  "city": "Lausanne",
  "country": "Switzerland",
  "age": 28,
  "gender": "other",
  "likes": [
   "Crêpes and lemon sorbet"
  ],
  "dislikes": [
   "Mushrooms"
  ],
  "pay": "pay"
 },
 {
  "id": "sample-8",
  "name": "Chiara",
  "city": "Lugano",
  "country": "Switzerland",
  "age": 30,
  "gender": "woman",
  "likes": [
   "Polenta, chestnuts and gelato"
  ],
  "dislikes": [
   "Pickles"
  ],
  "pay": "any"
 },
 {
  "id": "sample-9",
  "name": "Max",
  "city": "Chur",
  "country": "Switzerland",
  "age": 32,
  "gender": "man",
  "likes": [
   "Capuns and walnut tart"
  ],
  "dislikes": [
   "Blue cheese"
  ],
  "pay": "notpay"
 },
 {
  "id": "sample-10",
  "name": "Amélie",
  "city": "Geneva",
  "country": "Switzerland",
  "age": 24,
  "gender": "woman",
  "likes": [
   "Ramen, gyoza and iced matcha"
  ],
  "dislikes": [
   "Fennel"
  ],
  "pay": "pay"
 }
];
 return profiles.map((p,i)=>{
  const photos=[0,1,2].map(j=>{
   const key='fictional-'+i+'-'+j;
   photoLinks.set(key,{url:'https://fooddate.app/samples/portraits/'+i+'-'+j+'.jpg?v=37',until:Infinity});
   return key;
  });
  return {...p,photos,fictional:true};
 }).filter(p=>(profile.want==='all'||profile.want===p.gender)&&p.age>=(f.min_age??18)&&p.age<=(f.max_age??100)
   &&(!f.radius_km||distance(origin,p.city)<=Math.sin(f.radius_km/12742)**2))
 .sort((a,b)=>distance(origin,a.city)-distance(origin,b.city));
}
async function loadCandidates(){const request=++viewRequest;if(!user)return;{const member=user.id;
 void fetchQuota().catch(()=>{});
 const {data:status,error:statusError}=await (
  review?{data:profile}:db.from('profiles').select('moderation_status').eq('id',member).maybeSingle());
 if(statusError)throw statusError;
 if(request!==viewRequest||member!==user?.id||!profile)return;
 profile.moderation_status=status?.moderation_status||'rejected';
 candidates=[];
 if(profile.moderation_status==='approved'){
  heartbeat();refreshAlerts(false);if(!nativeApp&&!checkoutReady&&!hasPlus())void checkCheckout().catch(()=>{});
  const filters=discoverFilters();
  const incoming=rpc('incoming_likes',{web_app:true}).catch(()=>null);
  const {data,error:e}=review?{data:swissCards(profile,filters).filter(review.available)}:await db.rpc('discover_nearby',{...filters,recent:'any'});
  if(e)throw e;
  const rows=await incoming;
  if(request!==viewRequest||member!==user?.id)return;
  if(rows?.people)setIncoming(rows.people);
  const revealed=new Set((rows?.people||[]).filter(p=>!p.locked).map(p=>p.id));
  candidates=(data||[]).filter(p=>!revealed.has(p.id)&&p.country===profile.country&&!pendingDecisions.has(p.id));
 }
 const batch=candidates;
 await preparePhotos([profile,...batch.slice(0,4)]);
 if(request!==viewRequest||member!==user?.id)return;
 void preparePhotos(batch.slice(4)).catch(()=>{});
 if(request!==viewRequest||member!==user?.id)return}candidateIndex=0;photoIndex=0}
async function saveProfile(){clearTabs();if(draft.photos.length!==3)throw Error('Add all 3 profile photos.');const photos=[...draft.photos];for(let i=0;i<photos.length;i++){if(!review&&photos[i].startsWith('data:image/')){const blob=await (await fetch(photos[i])).blob();photos[i]=await storePhoto(blob)}}const row={id:user.id,name:draft.name.trim(),birthdate:draft.birthdate,gender:draft.gender,want:draft.want,country:draft.country.trim(),city:draft.city.trim(),likes:[draft.likes.join(', ').trim()],dislikes:(draft.dislikes||[]).join(', ').trim()?[(draft.dislikes||[]).join(', ').trim()]:[],pay:draft.pay,photos};if(review)review.me=row;else{const {error:e}=await db.from('profiles').upsert(row);if(e)throw e}profile={...row,moderation_status:'approved'};const wasEditing=editing;editing=false;signupOpen=false;credentials={email:'',password:'',consent:false};if(pendingFor(user.email))clearPending();if(wasEditing){await navigate('profile');return}page='discover';await loadCandidates();render()}
async function loadMatches(){
 if(page==='matches')void refreshAlerts();
 const owner=user.id,request=++matchRequest;

 const [{data,error},dates]=review?
  [{data:[...review.threads].sort((a,b)=>b.updated-a.updated).map(t=>({id:t.id,person:t.person,last_message:t.rows.at(-1)?.body}))},await upcomingDates()]:
  await Promise.all([db.rpc('my_matches'),upcomingDates().catch(()=>null)]);
 if(owner!==user?.id||request!==matchRequest)return;
 if(error)throw error;
 plannedDates=dates;invitationRequest++;signalInvites(dates);
 matches=(data||[]).map(m=>({id:m.id,person:m.person,last:m.last_message}));
 await preparePhotos(matches.map(m=>m.person));
}
async function loadMessages(id){
 if(review){
  if(currentMatch!==id)return;
  messages=[...(review.threads.find(t=>t.id===id)?.rows||[])];
  meetups=review.plans.filter(d=>d.match_id===id);
  renderMessages();return;
 }
 const g=++generation;
 let result,plans;{const [chat,meet]=await Promise.all([db.from('messages').select('id,sender,body,created_at').eq('match_id',id).order('created_at',{ascending:false}).order('id',{ascending:false}).limit(300),db.from('meetups').select('*').eq('match_id',id).order('created_at',{ascending:false}).limit(100)]);if(chat.error)throw chat.error;if(meet.error)throw meet.error;result=(chat.data||[]).reverse();plans=meet.data||[]}if(g===generation&&currentMatch===id){messages=result;meetups=plans;renderMessages()}}
function deferListRefresh(el,refresh){
 const state=scrollState(el,refresh);
 state.pending=state.touching||state.scrolling;
 return state.pending;
}
function refreshInboxWhenIdle(){
 if(page==='matches'&&!currentMatch&&user)renderMatches();
}
function refreshLikesWhenIdle(){
 if(page==='likes'&&candidateIndex<0&&user)renderDiscover(true);
}
function stopPoll(){clearInterval(poll);poll=null;generation++}
function startPoll(){stopPoll();poll=setInterval(async()=>{if(page!=='matches'||!user)return;try{const before=JSON.stringify([matches,plannedDates]);await loadMatches();if(page!=='matches'||!user)return;if(currentMatch&&!matches.some(m=>m.id===currentMatch)){closeDialog();currentMatch=null;messages=[];renderMatches();toast('This match is no longer available.');return}if(!currentMatch&&before!==JSON.stringify([matches,plannedDates]))refreshInboxWhenIdle();if(currentMatch)await loadMessages(currentMatch)}catch(e){console.warn(e.message)}},3500)}
const tabState=new Map();
let navSequence=0;
function clearTabs(){tabState.clear();navSequence++}
function rememberTab(){
 if(!user||!['discover','likes','matches'].includes(page)||root.querySelector('main[aria-busy=true]')||!root.querySelector('.discover-layout,.inbox,.deck'))return;
 const now=Date.now(),stamp=tabState.get(page)?.stamp||now;
 tabState.set(page,{owner:user.id,stamp,empty:!!root.querySelector(".quiet-hero"),people:candidates,index:candidateIndex,total:incomingTotal,expiry:likesExpiry,filters:JSON.stringify(discoverFilters())});
}
function pendingTab(tab){
 // No action controls until a profile has actually been selected.
 root.innerHTML=top()+'<main class="deck" data-view="'+E(tab)+'" aria-busy="true" aria-label="Loading"><section class="deck-card pending-card" aria-hidden="true"></section></main>';
 window.scrollTo(0,0);
}
function activateNav(p){
 if(!user)return;
 if(page===p&&!currentMatch&&!root.querySelector('.status-panel')){
  window.scrollTo(0,0);return;
 }
 void navigate(p).catch(error=>toast(error.message||'Could not open page.'));
}
async function navigate(p){

 let beatPending=page!==p,beatAt=null;
 function showScreen(draw){
  draw();
  if((beatPending||beatAt!==null)&&!reduceMotion()){
   const mark=root.querySelector('.top .brand-mark');
   const now=performance.now();
   if(beatPending)beatAt=now;
   if(mark&&now-beatAt<260){
    mark.style.animationDelay=(beatAt-now)+'ms';
    mark.classList.add('pulse');
    mark.addEventListener('animationend',()=>mark.classList.remove('pulse'),{once:true});
   }
  }
  beatPending=false;
 }
 rememberTab();
 const seq=++navSequence,owner=user.id;
 viewRequest++;stopPoll();page=p;candidateIndex=p==='likes'?-1:0;candidates=[];likesExpiry=0;incomingTotal=0;photoIndex=0;currentMatch=null;messages=[];
 const cached=tabState.get(p);
 const recent=cached&&cached.owner===owner&&Date.now()-cached.stamp<30000&&cached.filters===JSON.stringify(discoverFilters());
 const current=()=>seq===navSequence&&page===p&&user?.id===owner;

 if(recent&&!cached.empty&&(p==='discover'||(p==='likes'&&(!cached.expiry||cached.expiry>Date.now())&&!!cached.expiry))){
  candidates=cached.people;candidateIndex=p==='likes'?-1:cached.index;incomingTotal=cached.total;likesExpiry=cached.expiry;
  showScreen(renderDiscover);window.scrollTo(0,0);return;
 }
 if(p==='profile'){
  const ready=(profile.photos||[]).every(path=>(photoLinks.get(path)?.until||0)>Date.now()||path.startsWith('data:'));
  if(!ready){
   showScreen(()=>pendingTab(p));
   await preparePhotos([profile]).catch(()=>{});
  }
  if(current())showScreen(renderOwnProfile);
  return;
 }
 const empty=cached?.owner===owner&&cached.empty;
 const reuse=p==='matches'&&(matches.length>0||recent||empty);
 const prior=reuse?JSON.stringify([matches,plannedDates]):null;
 if(reuse){showScreen(renderMatches);window.scrollTo(0,0)}
 else if(empty&&p==='likes'){
  candidateIndex=-1;
  showScreen(renderDiscover);window.scrollTo(0,0);
 }else showScreen(()=>pendingTab(p));
 try{
  if(p==='matches'){await loadMatches();if(current())startPoll()}
  else if(p==='discover')await loadCandidates();
  else if(p==='likes')await loadLikes();
 }catch(e){
  if(current())root.innerHTML=top()+'<main class="app status-panel"><h2>Couldn’t load this page</h2><button class="btn" data-action="nav" data-value="'+E(p)+'">Try again</button></main>';
  return;
 }
 if(!current()||currentMatch)return;
 tabState.delete(p);
 if(reuse){if(prior!==JSON.stringify([matches,plannedDates]))refreshInboxWhenIdle();return}
 showScreen(render);window.scrollTo(0,0);
}
function haptic(kind){
 try{
  if(nativeApp)window.flutter_inappwebview?.callHandler('fooddateHaptic',kind)?.catch(()=>{});
  else navigator.vibrate?.({tap:12,hover:4,threshold:8,navigation:12,pass:14,date:22}[kind]);
 }catch{}
}
const reduceMotion=()=>window.matchMedia?.('(prefers-reduced-motion: reduce)')?.matches;
let afterMatch=null;
// Animate the tap independently of navigation, image loading and the decision request.
function pulseVisual(button){
 if(!button||reduceMotion())return;
 if(button.classList.contains('tap-pop'))return;
 button.classList.add('tap-pop');
 button.addEventListener('animationend',finishPop);
}
function finishPop(event){
 const button=event.currentTarget;
 if(event.target!==button||event.animationName!=='food-pop')return;
 button.classList.remove('tap-pop');
 button.removeEventListener('animationend',finishPop);
}
// A light tick when a mouse or pen enters a button. Ignore movement
// between the icon and other children, and avoid duplicate touch feedback.
document.addEventListener('pointerover',e=>{
 if(!['mouse','pen'].includes(e.pointerType)||e.buttons!==0)return;
 const button=e.target.closest('button:enabled');
 if(!button||e.relatedTarget?.closest?.('button:enabled')===button)return;
 if(button.closest('.match-row')&&!button.matches('.invite-action'))return;
 haptic('hover');
},{capture:true,passive:true});
// Activate buttons on contact. Native keyboard and accessibility clicks still work.
const contactSelector='button,[role="button"],input[type="submit"],input[type="button"]';
// Native clicks allow the platform to cancel a tap when a list starts scrolling.
function listControl(target){
 return target.closest('.chat-body,.meetup-card,[data-action=confirm-meetup-response],.inbox,.settings-list,.likes-list,.profile-editor,.settings,.liked-grid,.conversation-list,.dates-list,.settings-group,.setting-row,.setup-section,[role=listbox]')&&!target.closest('header,.nav,.deck-actions');
}
function contact(e,x){
 const choice=e.target.closest('#meetup-form .bill-choice label,#meetup-form summary');
 if(choice){
  if(e.cancelable)e.preventDefault();
  (choice.querySelector('input')||choice).click();haptic('tap');return;
 }
 if(listControl(e.target))return;
 const button=e.target.closest(contactSelector);
 const card=button?null:e.target.closest('.deck-card');
 if(card?.classList.contains('pending-card'))return;
 if(!button?.matches(contactSelector)&&!card?.turnAt)return;
 if(e.cancelable)e.preventDefault();
 if((root.inert&&root.contains(e.target))||button?.matches('.charge')&&(afterMatch||likeFeedback?.isConnected))return;
 if(card)card.turnAt(x);
 else if(!button.disabled&&button.getAttribute('aria-disabled')!=='true')button.dispatchEvent(new MouseEvent('click',{bubbles:true,cancelable:true,detail:1}));
}
document.addEventListener('touchstart',e=>{
 if(e.touches.length===1)contact(e,e.changedTouches[0].clientX);
},{capture:true,passive:false});
document.addEventListener('pointerdown',e=>{
 if(e.button===0&&e.pointerType!=='touch')contact(e,e.clientX);
},true);
document.addEventListener('click',e=>{
 if(e.isTrusted&&e.detail>0&&e.target.closest('#meetup-form .bill-choice label,#meetup-form summary')){e.preventDefault();e.stopImmediatePropagation();return}
 if(e.isTrusted&&e.detail>0&&!listControl(e.target)&&e.target.closest(contactSelector)){
  e.preventDefault();e.stopImmediatePropagation();
 }
},true);
// Capture before controls that handle pointerup replace their own DOM.
function controlFeedback(target){
 if(target.closest('.match-row')&&!target.closest('.invite-action'))return;
 const control=target.closest('button,a[href],[role=button],[role=option],[role=slider],[data-action],select,input[type=checkbox],input[type=radio],input[type=range],input[type=submit],input[type=button]');
 if(control?.matches('.charge')&&(afterMatch||likeFeedback?.isConnected))return;
 if(!control||control.matches(':disabled,[aria-disabled=true],.swipe-actions [data-action=swipe]'))return;
 haptic(control.closest('.nav')?'navigation':control.matches('.deck-actions [aria-label=Pass]')?'pass':control.matches('.deck-actions .charge')?'date':'tap');
}
document.addEventListener('pointerdown',e=>{
 if(e.button===0&&!listControl(e.target))controlFeedback(e.target);
},{capture:true,passive:true});
document.addEventListener('click',e=>{
 const button=e.target.closest('button:enabled');
 if(e.detail===0||listControl(e.target))controlFeedback(e.target);
 if(!button||button.closest('.nav,.deck-actions,.portrait-menu,.portrait-page,.portrait-note'))return;
 if(button.closest('.swipe-actions'))return;
 const visual=button.matches('.liked-person')?button:button.querySelector('.avatar')||
  (button.matches('.btn')||button.textContent.trim()?null:button.querySelector('svg'));
 pulseVisual(visual);
},true);
let overlayScroll=0;
function dialog(html){

 premiumRequest++;
 if(!overlay.firstElementChild){overlayScroll=window.scrollY;document.body.style.top=-overlayScroll+'px';document.documentElement.classList.add('modal-open');root.inert=true}
 overlay.innerHTML=`<div class="dialog-bg"><section class="dialog" role="dialog" aria-modal="true" tabindex="-1">${html}</section></div>`;overlay.querySelector('.dialog')?.focus({preventScroll:true})}
function closeDialog(){
 premiumRequest++;
 if(!overlay.firstElementChild)return;
 const advance=overlay.querySelector('[data-action="match-chat"]')?afterMatch:null;
 afterMatch=null;
 overlay.innerHTML='';root.inert=false;document.documentElement.classList.remove('modal-open');document.body.style.top='';window.scrollTo(0,overlayScroll);advance?.();queueMicrotask(openPendingReward);
}
function matchDialog(p,id){
 dialog(`<div class="match-celebration">
 <div class="match-pair" aria-hidden="true">${avatar(profile)}${avatar(p)}<img src="favicon.svg" alt="" width="40" height="40"></div>
 <h2 id="match-title">It’s a FoodDate!</h2>
 <p>You and ${E(p.name)} matched.</p>
 <div class="match-choices">
 <button type="button" class="close-icon" aria-label="Close match" data-action="close-dialog">${icon("x")}</button>
 <button class="btn" data-action="match-chat" data-value="${E(id)}">Start chat</button>
 </div>
 </div>`);
 overlay.querySelector('.dialog').setAttribute('aria-labelledby','match-title');
}
async function openMatch(id){if(page!=='matches'||!matches.some(m=>m.id===id))return;currentMatch=id;messages=[];meetups=[];
 renderConversation(matches.find(m=>m.id===id),true);
 const thread=root.querySelector('.conversation');
 try{await loadMessages(id)}catch(err){
  if(thread.isConnected&&currentMatch===id){currentMatch=null;renderMatches();throw err}
  return;
 }
 if(!thread.isConnected||page!=='matches'||currentMatch!==id)return;
 readChat(id);
 thread.querySelector('.chat-body').removeAttribute('aria-busy');

 thread.querySelector('.chat-form').inert=false;
 renderMessages(true);
}
async function removeMatch(){clearTabs();const id=currentMatch;if(!id||targetPerson()?.id!==safetyTarget?.id)return;
 if(review)review.action('remove_match',{match_to_remove:id});else{const {error:e}=await db.rpc('remove_match',{match_to_remove:id});if(e)throw e}currentMatch=null;messages=[];await loadMatches();closeDialog();renderMatches();refreshAlerts();toast('Match removed.')}
async function uploadPhoto(file){if(!file||setupBusy||photoBusy)return;const target=draft;photoBusy=true;try{if(!file.type.startsWith('image/'))throw Error('Choose an image file.');if(file.size>20*1024*1024)throw Error('Choose an image smaller than 20 MB.');const bitmap=await createImageBitmap(file);const scale=Math.min(1,1000/Math.max(bitmap.width,bitmap.height));const canvas=document.createElement('canvas');canvas.width=Math.max(1,Math.round(bitmap.width*scale));canvas.height=Math.max(1,Math.round(bitmap.height*scale));const ctx=canvas.getContext('2d');ctx.fillStyle='#fff';ctx.fillRect(0,0,canvas.width,canvas.height);ctx.drawImage(bitmap,0,0,canvas.width,canvas.height);bitmap.close();if(draft!==target)return;const url=canvas.toDataURL('image/jpeg',.72);draft.photos[Math.min(photoSlot,draft.photos.length)]=url;renderSetup()}finally{photoBusy=false}}
async function storePhoto(blob){const path=`${user.id}/${crypto.randomUUID()}.jpg`;const {error:e}=await db.storage.from('profile-photos').upload(path,blob,{contentType:'image/jpeg'});if(e)throw e;return path}

const authReturn='https://fooddate.app/';
function forgotPassword(){
 const address=document.getElementById('email')?.value.trim()||'';
 dialog(`<h2>Reset your password</h2><p>Enter your FoodDate email to request a reset link.</p>
 <form id="request-reset"><div class="field"><label for="reset-email">Email address</label><input type="email" id="reset-email" name="email" autocomplete="email" value="${E(address)}" required></div>
 <p role="alert" class="notice"></p><div class="dialog-actions"><button class="btn secondary full" type="button" data-action="close-dialog">Cancel</button><button class="btn full" type="submit">Send reset link</button></div></form>`);
}
async function requestReset(form){
 const email=String(new FormData(form).get('email')).trim().toLowerCase();
 const {error:err}=await db.auth.resetPasswordForEmail(email,{redirectTo:authReturn});
 if(!form.isConnected)return;
 if(err){form.querySelector('[role=alert]').textContent=err.status===429?'Please wait before requesting another link.':'Couldn’t send a reset link. Please try again later.';return}
 dialog('<h2>Check your email</h2><p>If this address has a FoodDate account, you’ll receive a link to choose a new password.</p><button type="button" class="btn full" data-action="close-dialog">Back to login</button>');
}
let recoveryOwner=null;
function showRecovery(){
 recoveryOwner=user.id;
 root.innerHTML=`<main class="auth"><section class="auth-main"><div class="auth-box">
 <div class="auth-brand">${logo()}</div><h1 class="recovery-heading">Choose a new password</h1>
 <form id="finish-reset"><div class="field"><label for="reset-new">New password</label><input id="reset-new" name="next" type="password" autocomplete="new-password" required minlength="8" placeholder="At least 8 characters"></div>
 <div class="field"><label for="reset-repeat">Confirm password</label><input id="reset-repeat" name="repeat" type="password" autocomplete="new-password" required minlength="8"></div>
 <div class="notice" id="notice" role="alert"></div><button type="submit" class="btn full">Save password</button>
 <button class="btn secondary full" type="button" data-action="logout">Cancel</button></form></div></section></main>`;
}
async function finishReset(form){
 const fields=new FormData(form),password=String(fields.get('next'));
 if(password!==fields.get('repeat'))throw Error('The passwords don’t match.');
 const {data,error:sessionError}=await db.auth.getSession();
 if(!form.isConnected||!recoveryOwner||sessionError||data.session?.user.id!==recoveryOwner||user?.id!==recoveryOwner)throw Error('Please request a new reset link.');
 const {error:err}=await db.auth.updateUser({password});
 if(err)throw err;
 recoveryOwner=null;
 await db.auth.signOut({scope:'local'});
 sessionEnded();toast('Password updated. Log in with your new password.');
}
// Remember the unobstructed viewport before the software keyboard opens.
let loginViewport;
function measureLogin(){
 if(!document.getElementById('auth-form')||document.activeElement?.matches('input'))return;
 const width=innerWidth,height=innerHeight;
 if(!loginViewport||width!==loginViewport.width||height>=loginViewport.height)
  loginViewport={width,height};
}
function releaseLoginSize(){
 const html=document.documentElement;
 html.classList.remove('signin-resizing');
 html.style.removeProperty('--signin-height');
 html.style.removeProperty('--signin-gutter');
}
window.addEventListener('resize',()=>{
 if(loginViewport&&(innerWidth!==loginViewport.width||innerHeight>=loginViewport.height))releaseLoginSize();
 measureLogin();
});
function finishLoginInput(form){
 const html=document.documentElement;
 if(loginViewport&&loginViewport.width===innerWidth&&loginViewport.height>innerHeight){
  const h=loginViewport.height;
  html.style.setProperty('--signin-height',h+'px');
  html.style.setProperty('--signin-gutter',innerWidth<=520&&h<=799?Math.max(12,Math.min(16,h*.02))+'px':getComputedStyle(html).getPropertyValue('--gutter'));
  html.classList.add('signin-resizing');
 }
 if(form.contains(document.activeElement))document.activeElement.blur();
 window.scrollTo(0,0);
}
async function authSubmit(form){finishLoginInput(form);const fd=new FormData(form),email=String(fd.get('email')).trim().toLowerCase(),pass=String(fd.get('password'));if(email===reviewerEmail)return startReview(pass);{const result=await db.auth.signInWithPassword({email,password:pass});if(result.error)throw result.error;user=result.data.user}await loadProfile()}
async function createAccount(){const email=credentials.email.trim().toLowerCase(),pass=credentials.password;{const result=await db.auth.signUp({email,password:pass,options:{emailRedirectTo:authReturn,data:{terms_version:'2026-12-16',adult_confirmed:true}}});if(result.error)throw result.error;if(!result.data.session){const saved=rememberPending(email);signupOpen=false;credentials={email:'',password:'',consent:false};draft=null;renderLogin();document.getElementById('email').value=email;error(saved?'Check your email to confirm your account, then log in here to finish creating your profile.':'Check your email to confirm your account, then log in. You may need to enter your profile details again.');window.scrollTo(0,0);return}user=result.data.user}signupOpen=false;credentials={email:'',password:'',consent:false};try{await saveProfile()}catch(e){renderSetup();throw e}}
async function logout(){
 clearTabs();
 usageCommand('off');
 if(review){
  try{localStorage.removeItem(reviewKey);sessionStorage.removeItem(reviewKey)}catch{}
  localFilters.delete(locationKey());
  try{for(const k of ['fooddate.pin.'+user.id,locationKey(),'fooddate-read-'+user.id])localStorage.removeItem(k)}catch{}
  review=null;clearAlerts();stopPoll();viewRequest++;matchRequest++;afterMatch=null;closeDialog();photoLinks.clear();warmPhotos.clear();
  profile=user=draft=quota=currentMatch=safetyTarget=null;matches=[];messages=[];meetups=[];plannedDates=[];candidates=[];
  incomingTotal=likesExpiry=candidateIndex=photoIndex=0;loading=editing=signupOpen=checkoutReady=false;page='discover';renderAuth();return;
 }
 plannedDates=[];matchRequest++;if(pushDevice())await syncDevice('disable').catch(()=>pushCommand('disable').catch(()=>{}));clearAlerts();candidates=[];likesExpiry=0;incomingTotal=0;quota=null;checkoutReady=false;stopPoll();photoLinks.clear();warmPhotos.clear();{const {error:e}=await db.auth.signOut();if(e)throw e}user=null;profile=null;draft=null;editing=false;signupOpen=false;credentials={email:'',password:'',consent:false};clearPending();currentMatch=null;messages=[];closeDialog();renderAuth()}
let photoSlot=0;
let safetyTarget=null;
const reasonOptions=['Harassment or abuse','Inappropriate photo or text','Underage user','Fake profile or scam','Copyright or intellectual property','Other'];
const legalLinks=()=>!nativeApp?`<div class="legal-links"><a class="safety-link" href="/privacy/">Privacy policy</a><a class="safety-link" href="/tos/">Terms &amp; guidelines</a><a class="safety-link" href="/support/">Support</a></div>`:`<div class="legal-links"><button class="safety-link" data-action="legal" data-value="privacy">Privacy policy</button><button class="safety-link" data-action="legal" data-value="terms">Terms & guidelines</button><button class="safety-link" data-action="legal" data-value="support">Support</button></div>`;
function legal(kind){let title='',body='';const contact=`<a href="mailto:${E(SUPPORT_EMAIL)}">${E(SUPPORT_EMAIL)}</a>`;const operator=`<p>${E(OPERATOR)}<br>${E(OPERATOR_ADDRESS)}<br>${E(SITE_DOMAIN)}<br>${contact}</p>`;if(kind==='privacy'){title='Privacy policy';body=`<p class="muted small">Last updated: 19 December 2026</p><h3>1. Data controller</h3><p>${E(OPERATOR)}, Switzerland<br>${contact}</p><p>For the postal address, see section 1 of the Terms &amp; guidelines.</p><h3>2. Information we process</h3><p>FoodDate processes your email address, account information, name, birthdate, gender, dating preferences, food and drink preferences, payment preferences, country, city, profile photos, swipes, matches, messages, meetup proposals, blocks and safety reports as applicable. We record recent activity while the app is open and display online or last seen status to eligible members. All members can see who liked them before matching. If you turn on Android notifications, FoodDate stores a device token and sends generic alerts through Firebase Cloud Messaging. You can disable them in Settings. City suggestions use GeoNames (geonames.org, CC BY 4.0), filtered and grouped by country. Dating preferences may reveal sensitive information about your sexual orientation.</p><h3>3. How we use your information</h3><h3>Optional usage analytics</h3><p>With your permission, Google Analytics for Firebase helps us understand which features people use. It receives actions, screens, platform, device and session information and uses cookies or app identifiers. Our click events exclude messages, profile details, typed text and tap positions. We do not record your screen. Analytics is off by default. You can change your choice here for this account on this device.</p>${usageControl()}<p>We use this information to provide account access, create and display profiles, suggest potential dates, enable mutual matches, facilitate messaging and meetup planning, maintain safety and respond to support requests. FoodDate does not process restaurant payments. Stripe, Apple or Google processes optional Like purchases. We use an account identifier, checkout reference and payment status to activate and manage access. This version does not include advertising, advertising trackers or precise GPS location collection. We do not sell personal data.</p><h3>4. Who can see your information</h3><p>Eligible members can see your dating profile. Your matches can see messages and meetup proposals you share with them. Your email is not displayed on your profile. Other members see your age, never your full birthdate. Profile photos are stored privately. Anyone with a temporary photo link can view it until it expires. Authorized service providers and personnel may process information as necessary to operate the service, investigate reports or comply with legal obligations.</p><h3>5. Storage and service providers</h3><p>FoodDate uses Supabase for live account authentication, application data and profile photo storage. The live app loads its Supabase client library from esm.sh. Website hosting and these providers may process technical connection data, including IP addresses. Supabase may use subprocessors to provide its services. See the <a href="https://supabase.com/legal/customer-resources/data-processing-addendum" target="_blank" rel="noopener noreferrer">Supabase Data Processing Addendum</a> and <a href="https://supabase.com/legal/privacy-resources/data-residency-and-transfers-faq" target="_blank" rel="noopener noreferrer">data residency and transfers information</a>. The project region, countries of processing and applicable transfer safeguards must be confirmed before public launch.</p>${''}<h3>6. Retention and deletion</h3><p>You can edit your profile or request permanent account deletion in Settings. Data is retained only for as long as necessary for the service, safety investigations, legal obligations or the establishment and defence of legal claims. Deletion is subject to successful backend processing and applicable legal retention requirements. Deleted data may remain in backups until the relevant backup retention period expires. Safety reports may be retained separately where necessary for investigation or legal obligations. The backup and safety report retention periods must be confirmed before public launch. Copies held independently by other members may remain.</p><h3>7. Your privacy rights</h3><p>Subject to applicable law, you may request access to your personal data, correction, deletion, a copy or transfer of your data where applicable, or object to or request restrictions on processing. You may withdraw consent where processing relies on consent. Send privacy requests to ${contact}. We may need to verify your identity. You may also contact the Swiss Federal Data Protection and Information Commissioner (FDPIC) at <a href="https://www.edoeb.admin.ch/" target="_blank" rel="noopener noreferrer">edoeb.admin.ch</a> or another competent authority.</p><h3>8. Changes and contact</h3><p>We will update this policy when our practices change and provide notice or request renewed consent where required. For questions or privacy requests, contact ${contact}.</p>`}else if(kind==='terms'){title='Terms & community guidelines';body=`<p class="muted small">Last updated: 16 December 2026</p><h3>1. Operator</h3>${operator}<h3>2. Eligibility and accounts</h3><p>FoodDate is for adults aged 18 and over. Provide accurate profile information and use only photos and content you have permission to share. Keep your login details secure.</p><h3>3. Dating and meetups</h3><p>FoodDate helps people discover potential dates and arrange food and drink meetups. A match or accepted meetup does not create an obligation to attend, pay for a meal or enter a relationship. Payment preferences refer only to ordinary food and drink expenses. FoodDate does not process restaurant payments or make restaurant reservations. Meet in public, communicate your boundaries and never share financial information with strangers. FoodDate does not guarantee the identity, conduct or availability of other members.</p><h3>4. Community standards</h3><p>Harassment, threats, hate speech, nudity, sexual exploitation, child sexual abuse or exploitation, scams, impersonation, spam, solicitation of paid sexual services and intellectual property infringement are prohibited. Do not publish another person's private information without permission.</p><h3>5. Safety and moderation</h3><p>Report violations from a profile or conversation. Block members to prevent further contact. FoodDate may investigate reports, remove prohibited content or restrict or terminate accounts for violations. Contact ${contact} for safety concerns, copyright complaints or requests to review moderation decisions.</p><h3>6. Account termination</h3><p>You may stop using FoodDate and delete your account through Settings. Any retention of information is governed by the privacy policy and applicable law.</p><h3>Likes</h3><p>Claim five Likes in your profile every 12 hours. Sending a Like uses one from your balance, including when you like someone back. Claimed and purchased Likes carry over. Purchases are one-time and credited after verification. Contact ${contact} for purchase support.</p><h3>7. Applicable law</h3><p>These terms are governed by Swiss law, subject to mandatory consumer protections and other applicable legal rights. Nothing in these terms excludes liability or rights that cannot legally be excluded.</p><h3>8. Contact</h3><p>For questions about these terms, contact ${contact}.</p>`}else{title='Help & support';body=`<p>For account, privacy, safety and copyright concerns, contact ${contact}.</p><p>To report a member, use the menu on their profile or in chat. Include relevant details without sharing unnecessary private information.</p>`}dialog(`<h2>${title}</h2>${body}<button class="btn secondary full" data-action="close-dialog">Close</button>`)}
const clickNames=new Set("'''
    '$_usageActions'
    r'''".split(' '));
const measurementId='G-HM80SS5BCT';
const clickKey=()=> 'fooddate.analytics.firebase.v1.'+user.id;
function usageEnabled(){
 if(!user||review||!profile)return false;
 try{return localStorage.getItem(clickKey())==='yes'}catch{return false}
}
function usageControl(){
 return user&&profile&&!review?`<label class="usage-control"><input type="checkbox" id="usage-opt" ${usageEnabled()?'checked':''}>Share usage analytics</label>`:'';
}
let analyticsClient,analyticsQueue=Promise.resolve();
function usageCommand(action='',screen=''){
 const owner=user?.id;
 const enabled=usageEnabled()&&action!=='off';
 analyticsQueue=analyticsQueue.then(async()=>{
  if(enabled&&(!usageEnabled()||owner!==user?.id))return;
  if(nativeApp){
   await window.flutter_inappwebview?.callHandler('fooddateAnalytics',enabled?action:'off',screen);
   return;
  }
  window['ga-disable-'+measurementId]=!enabled;
  if(!enabled&&!analyticsClient)return;
  if(!analyticsClient){
   window.dataLayer=window.dataLayer||[];
   analyticsClient=function(){window.dataLayer.push(arguments)};
   analyticsClient('consent','default',{ad_storage:'denied',ad_user_data:'denied',ad_personalization:'denied',analytics_storage:'granted'});
   analyticsClient('js',new Date());
   analyticsClient('config',measurementId,{send_page_view:false,allow_google_signals:false,allow_ad_personalization_signals:false});
   const tag=document.createElement('script');
   tag.async=true;tag.src='https://www.googletagmanager.com/gtag/js?id='+measurementId;
   document.head.appendChild(tag);
  }
  if(!action||!enabled)analyticsClient('consent','update',{analytics_storage:enabled?'granted':'denied'});
  if(enabled&&action&&usageEnabled()&&owner===user?.id)analyticsClient('event','fooddate_click',{send_to:measurementId,action,screen,platform:'web'});
 }).catch(()=>{});
 return analyticsQueue;
}
document.addEventListener('change',e=>{
 const box=e.target;
 if(box.id!=='usage-opt'||!user||review)return;
 try{if(box.checked)localStorage.setItem(clickKey(),'yes');else localStorage.removeItem(clickKey());
  usageCommand(box.checked?'':'off');
 }catch{box.checked=usageEnabled();toast('Could not save this setting.')}
});
function countClick(action,dialog=false){
 if(!usageEnabled()||!clickNames.has(action))return;
 const screen=dialog?'dialog':editing?'edit':page==='matches'&&currentMatch?'chat':page;
 if(!['discover','likes','matches','profile','settings','edit','chat','dialog','feedback'].includes(screen))return;
 return usageCommand(action,screen);
}
function classifyTap(target){
 if(target.closest('.usage-control,.profile-photo,input[type=password],input[type=file],[data-action="reveal"]'))return;
 const el=target.closest('[data-action],button,a,input,textarea,select,[role=option],label');
 if(!el)return target.matches('.dialog-bg')?'backdrop':'surface';
 const a=el.dataset.action;
 if(a==='swipe')return el.dataset.value==='yes'?'date':'pass';
 if(a==='nav')return ['discover','likes','matches','profile'].includes(el.dataset.value)?el.dataset.value:'button';
 if(a&&clickNames.has(a))return a;
 if(el.matches('button[type=submit]')&&el.form)return 'submit-'+el.form.id.replace(/-form$/,'');
 if(el.matches('label'))return;
 if(el.matches('[role=option]'))return 'option';
 if(el.matches('input,textarea,select'))return 'field';
 return el.matches('a')?'link':'button';
}
document.addEventListener('click',e=>{
 if(!e.isTrusted||!usageEnabled())return;
 countClick(classifyTap(e.target),overlay.contains(e.target));
},true);
function settingsRow(label,action,value='',danger=false){return `<button class="setting-row ${danger?'danger':''}" data-action="${action}" data-value="${value}"><span>${label}</span>${rowArrow}</button>`}
const androidClient=nativeApp&&document.documentElement.dataset.platform==='android';
const pushCommand=action=>window.flutter_inappwebview.callHandler('fooddateNotifications',action);
function pushDevice(){
 try{const saved=JSON.parse(localStorage.getItem('fooddate-android'));return saved?.owner===user?.id?saved.token:null}catch{return null}
}
let pushBusy=false;
async function syncDevice(action){
 if(review||!androidClient||pushBusy||!user)return;
 const owner=user.id,old=pushDevice();
 if(action==='refresh'&&!old)return;
 pushBusy=true;
 try{
  if(action==='disable'){
   if(old)await rpc('android_alerts',{device:old,enabled:false});
   localStorage.removeItem('fooddate-android');
   await pushCommand('disable');return;
  }
  if(action==='enable'){
   const response=await fetch(SUPABASE_URL+'/functions/v1/android-push',{cache:'no-store'});
   if(!response.ok||!(await response.json()).configured){toast('Push setup is pending. In-app notifications are available.');return}
  }
  if(action==='refresh'&&(await pushCommand('status'))!=='ready')return;
  const token=await pushCommand('enable');
  if(owner!==user?.id)return;
  if(typeof token!=='string'||token.length<40){if(action==='enable')toast('Check FoodDate notification permissions in Android settings.');return}
  if(old&&old!==token)await rpc('android_alerts',{device:old,enabled:false});
  await rpc('android_alerts',{device:token,enabled:true});
  if(owner===user?.id)localStorage.setItem('fooddate-android',JSON.stringify({owner,token}));
 }finally{pushBusy=false}
}
function androidSettings(){if(review)return '';
 if(!androidClient)return '';
 return '<div class="settings-group"><h2>Notifications</h2>'+settingsRow(pushDevice()?'Turn off Android notifications':'Turn on Android notifications','push-toggle')+'<p class="muted small">Likes, new messages and confirmed dates. Reminders arrive 24 hours and 1 hour before a date.</p></div>';
}
function renderOwnProfile(){
 photoIndex=0;
 renderDeck({...profile,id:user.id},true,true);
 window.scrollTo(0,0);
}
function membershipStatus(){
 return `<section class="settings-group"><h2>Shop</h2>${settingsRow('<span class="settings-shop-label">Open shop <span class="settings-shop-balance">'+icon('heart')+walletText()+'</span></span>','premium')}</section>`;
}
function renderFeedback(){
 root.innerHTML=`<header class="conversation-head settings-head"><button type="button" class="thread-back" data-action="feedback-back" aria-label="Back to settings">${rowArrow}</button><h1>Share feedback</h1></header><main class="app settings"><form id="feedback-form" class="settings-group"><label class="field" for="feedback-message">What would you like us to improve?</label><textarea class="input" id="feedback-message" name="message" rows="6" maxlength="2000" required placeholder="Share your suggestion…"></textarea><button class="btn full" type="submit">Send feedback</button></form></main>`;
}
async function sendFeedback(form){
 const field=form.elements.namedItem('message'),message=field.value.trim();
 if(!message){field.focus();toast('Write a suggestion first.');return}
 if(review){toast('Review account · Feedback was not sent.');return}
 field.readOnly=true;
 try{
  const {error:err}=await db.from('app_feedback').insert({message});
  if(err)throw err;
  form.reset();toast('Thanks for helping improve FoodDate!');
 }catch{toast('Couldn’t send feedback. Please try again.')}
 finally{field.readOnly=false}
}
const doubleSKU='fooddate_gift_30d',annualSKU='fooddate_gift_365d';
let syncOfferPending=false;
window.syncAppleOffer=()=>{
 if(!appleClient||!profile||!user)return;
 if(storeBusy){syncOfferPending=true;return}
 void applePass('entitlement');
};
async function webDouble(button,term){
 if(nativeApp||review||checkingOut||!user)return;
 const portal=term==='portal';
 if(!portal&&!checkoutReady)return;
 const owner=user.id;
 checkingOut=true;button.disabled=true;
 try{
  const {data,error}=await db.functions.invoke('premium',{body:{action:portal?'portal':'gift-upgrade',term}});
  if(owner!==user?.id)return;
  if(data?.reason==='pending')return toast('Another checkout is open. Finish or cancel it first.');
  if(data?.reason==='active')return toast('You already have an active gift pass.');
  if(error||!data?.url||new URL(data.url).origin!==(portal?'https://billing.stripe.com':'https://checkout.stripe.com'))throw Error();
  location.assign(data.url);
 }catch{toast('Could not open Stripe. Please try again.')}
 finally{checkingOut=false;button.disabled=false}
}
function doublePanel(){
 if(nativeApp&&!appleClient)return '';
 const factor=Number(quota?.gift_factor||1);
 const prices=[0,0,3990,6990,8990];
 const active=Date.parse(quota?.double_until)>Date.now();
 const manage=!nativeApp&&user&&manageDoubleFor===user.id&&!review;
 const buttons=[2,3,4].filter(t=>t>factor).map(t=>{
  const term=factor+'_'+t;
  const price=appleClient?storePrices['fooddate_gift_'+term]:'CHF '+((prices[t]-prices[factor])/100).toFixed(2);
  const enabled=quota&&price&&!storeBusy&&!checkingOut&&(appleClient||(!review&&checkoutReady));
  return `<button class="btn full shop-action" data-action="${appleClient?'gift-pass-buy':'stripe-double'}" data-value="${term}" ${enabled?'':'disabled'}>${t}× for life — ${price?E(price):'Unavailable'}</button>`;
 }).join('');
 return `<section class="double-likes web-plans"><h3><strong>${giftIcon()} Gift Likes Claim Multiplicator</strong></h3>
 <p>${factor>1?factor+'× active. ':''}${factor===4?'Claim 20 likes every 12 hours.':active?'Active until '+new Date(quota.double_until).toLocaleDateString():'Every 12 hours, claim '+[2,3,4].filter(t=>t>factor).map(t=>t*5).join(' / ')+' likes.'}</p>
 ${manage?'<button class="btn full shop-action" data-action="stripe-double" data-value="portal">Manage subscription</button>':active?'':buttons}</section>`;
}
const rewardRegions={"zuerich": "Zürich", "bern": "Bern", "luzern": "Luzern", "uri": "Uri", "schwyz": "Schwyz", "obwalden": "Obwalden", "nidwalden": "Nidwalden", "glarus": "Glarus", "zug": "Zug", "freiburg": "Freiburg", "solothurn": "Solothurn", "basel-stadt": "Basel-Stadt", "basel-landschaft": "Basel-Landschaft", "schaffhausen": "Schaffhausen", "appenzell-ausserrhoden": "Appenzell Ausserrhoden", "appenzell-innerrhoden": "Appenzell Innerrhoden", "st-gallen": "St. Gallen", "graubuenden": "Graubünden", "aargau": "Aargau", "thurgau": "Thurgau", "tessin": "Tessin", "waadt": "Waadt", "wallis": "Wallis", "neuenburg": "Neuenburg", "genf": "Genf", "jura": "Jura"};
let pendingRewardRegion=null;
function openPendingReward(){
 if(!pendingRewardRegion||!user||!profile||editing||overlay.firstElementChild)return;
 const region=pendingRewardRegion;
 pendingRewardRegion=null;
 void showRewards(region);
}
window.receiveRewardLink=slug=>{
 if(!Object.hasOwn(rewardRegions,slug))return;
 pendingRewardRegion=rewardRegions[slug];
 openPendingReward();
};
if(!nativeApp){
 const region=new URLSearchParams(location.search).get('reward');
 if(region)window.receiveRewardLink(region);
}
function rewardSettings(){
 if(review&&androidClient)return '';
 return '<section class="settings-group"><h2>Community rewards</h2>'+settingsRow(androidClient?'Your rewards':'Redeem code','rewards')+'</section>';
}
async function showRewards(region=null){
 const terms='<p>Check the offer details in the App Store before redeeming.</p>';
 dialog(optionsHeader(region||'Redeem code')+`<div class="reward-content">
 ${appleClient?terms+'<button class="btn full" data-action="apple-redeem">Redeem in App Store</button>':''}
 ${!nativeApp?`<form id="apple-code-form">
 <input class="input" id="apple-code" aria-label="App Store code" required maxlength="64" pattern="[A-Za-z0-9]+" autocapitalize="characters" autocomplete="off" spellcheck="false" placeholder="Enter code">
 ${terms}<button type="submit" class="btn full">Continue to App Store</button></form>`:''}
 <div id="reward-history"></div></div>`);
 const list=overlay.querySelector('#reward-history');
 if(review){list.textContent=review.doubleUntil?'2× Gift Box · Sandbox':'';return}
 try{
  const items=await rpc('my_rewards');
  const date=value=>new Date(value).toLocaleDateString(undefined,{day:'numeric',month:'short',year:'numeric'});
  list.innerHTML=items.length?'<details><summary>Redeemed offers ('+items.length+')</summary>'+items.map(item=>'<article>2× Gift Box · '+E(date(item.redeemed))+'<br>'+(item.active?'Active until '+E(date(item.expires)):'Inactive')+'</article>').join('')+'</details>':androidClient?'No offers redeemed yet.':'';
 }catch{list.textContent='Could not load rewards. Reopen to retry.'}
}
function renderSettings(checking=false){const scroll=root.querySelector('.settings-list')?.scrollTop||0;root.innerHTML=`<header class="conversation-head settings-head"><button type="button" class="thread-back" data-action="nav" data-value="${settingsOrigin}" aria-label="Back">${rowArrow}</button><h1>Settings</h1></header><main class="app settings settings-list"><!--mobile-notice-->${membershipStatus(checking)}${rewardSettings()}${review?`<section class="settings-group"><h2>Test account</h2><p>Profiles, chats and dates are fictional. Nothing is sent to real members.${nativeApp?'':' No real charges are made.'} Signing in again starts fresh.</p>${settingsRow('Reset preview','reset-preview')}</section>`:''}${androidSettings()}<div class="settings-group"><h2>Account</h2><p class="muted small">${E(user.email||'')}</p>${settingsRow('Edit profile','edit')}${review?'':settingsRow('Change password','password')}</div><div class="settings-group"><h2>Privacy & safety</h2>${settingsRow('Blocked accounts','blocked')}${settingsRow('Privacy policy','legal','privacy')}${settingsRow('Terms & community guidelines','legal','terms')}${settingsRow('Help & support','legal','support')}</div><div class="settings-group">${settingsRow('Share feedback','feedback')}</div><div class="settings-group"><h2>Account management</h2>${appleClient?settingsRow('Restore purchases','apple-restore'):''}${settingsRow('Sign out','logout')}${settingsRow('Delete account permanently','delete-account','',true)}</div></main>`;root.querySelector('.settings-list').scrollTop=scroll}
async function rpc(name,args={}){
 if(review&&name!=='city_options')return review.action(name,args);
 const {data,error:e}=await db.rpc(name,args);if(e)throw e;return data}
function targetPerson(){return page==='matches'?matches.find(m=>m.id===currentMatch)?.person:candidates[candidateIndex]}
function optionsHeader(title){
 return `<div class="filters-title options-title"><h2>${E(title)}</h2><button type="button" class="close-icon" aria-label="Close" data-action="close-dialog">${icon('x')}</button></div>`;
}
function safetyMenu(){safetyTarget=targetPerson();if(!safetyTarget||(safetyTarget.fictional&&!review))return;dialog(`${optionsHeader(page==='matches'?'Chat options':'Profile options')}${settingsRow('Report profile or conversation','report')}${settingsRow('Block this person','block','',true)}${page==='matches'?settingsRow('Remove match','unmatch'):''}`)}
async function blockPerson(){clearTabs();const p=safetyTarget;if(!p)return;await rpc('block_person',{target_id:p.id});closeDialog();await navigate(page==='matches'?'matches':'discover');toast('Account blocked.')}
async function blockedList(){const list=await rpc('blocked_people');dialog(`<h2>Blocked accounts</h2>${list.length?list.map(p=>`<div class="setting-row"><span>${E(p.name)}</span><button class="btn ghost" data-action="unblock" data-value="${E(p.id)}">Unblock</button></div>`).join(''):'<p>No blocked accounts.</p>'}<button class="btn secondary full" data-action="close-dialog">Close</button>`)}
async function deleteAccount(password){if(review){toast('Disabled for review account');return}{const {data,error:err}=await db.functions.invoke('delete-account',{body:{confirm:true,password}});if(err||!data?.deleted)throw Error('Account deletion could not finish. Please retry or contact support.');usageCommand('off');if(androidClient){localStorage.removeItem('fooddate-android');await pushCommand('disable').catch(()=>{})}await db.auth.signOut({scope:'local'})}clearAlerts();stopPoll();user=null;profile=null;draft=null;matches=[];messages=[];candidates=[];currentMatch=null;editing=false;page='discover';closeDialog();renderAuth();toast('Account deleted.')}

document.addEventListener('input',e=>{const c=e.target.dataset.credential;if(c)credentials[c]=c==='consent'?e.target.checked:e.target.value;if(e.target.dataset.field&&e.target.matches('input,textarea,select')&&draft)setDraft(e.target.dataset.field,e.target.value)});
document.addEventListener('change',async e=>{if(e.target.id==='birthdate'&&draft)setDraft('birthdate',e.target.value);if(e.target.id==='photo-input'){try{await uploadPhoto(e.target.files[0])}catch(err){error(err.message)}}});
document.addEventListener('keydown',e=>{if(e.target.matches('.photo-slot[data-action]')&&['Enter',' '].includes(e.key)){e.preventDefault();e.target.click()}if(e.key==='Escape'&&overlay.innerHTML)closeDialog()});
document.addEventListener('click',async e=>{const b=e.target.closest('[data-action]');if(!b)return;const a=b.dataset.action,v=b.dataset.value;
 if(b.matches('.caught button.invite')){
  b.getAnimations().filter(x=>x.id==='invite-press').forEach(x=>x.cancel());
  b.animate([{backgroundColor:'#c4c8d0'},{backgroundColor:'#c4c8d0'}],{duration:160,id:'invite-press'});
 }
 try{switch(a){case'forgot-password':forgotPassword();break;case'reveal':{
 const input=document.getElementById(b.getAttribute('aria-controls'));
 const show=input.type==='password';
 input.type=show?'text':'password';
 b.textContent=show?'Hide':'Show';
 b.setAttribute('aria-pressed',String(show));
 b.setAttribute('aria-label',b.textContent+' password');
 break}
case'starter':{
 const field=document.querySelector('#chat-form input');
 if(field){if(!field.value.trim()||field.value===field.dataset.starter){field.value=b.textContent;field.dataset.starter=field.value}field.focus()}
 break}
case'retry-init':b.disabled=true;if(nativeApp)await init();else location.reload();break;
case'retry-apple-catalog':{
 b.disabled=true;
 await loadStorePrices();
 if(b.isConnected){
  const panel=overlay.querySelector('.plus-content');
  if(panel)panel.innerHTML=planCard();
 }
 break;
}
case'google-pass':await startPlay(b);break;
case'apple-redeem':await applePass('redeem',b);break;
case'apple-restore':await applePass('restore',b);break;
case'stripe-double':await webDouble(b,b.dataset.value);break;
case'gift-pass-buy':await applePass('buy',b,'fooddate_gift_'+b.dataset.value);break;
case'apple-pass':await applePass('buy',b);break;
case'reset-preview':
 if(review&&!storeBusy)dialog(`<h2>Reset preview?</h2><p>Restore the original profiles, likes, matches and chats. Your preview changes will be cleared.</p><button class="btn full" data-action="confirm-reset-preview">Reset preview</button><button class="btn full secondary" data-action="close-dialog">Cancel</button>`);
 break;
case'confirm-reset-preview':
 if(review&&user?.email===reviewerEmail&&!storeBusy){
  b.disabled=true;
  try{localStorage.removeItem('fooddate.review.wallet');localStorage.removeItem('fooddate.reviewer.likeReset');localStorage.removeItem('fooddate.reviewer.likeReset.count')}catch{}
  await logout();
  await openReviewTab(null);
  window.scrollTo(0,0);
  toast('Preview reset');
 }
 break;
case'daily-profile':closeDialog();await navigate('profile');break;
case'wallet-menu':await openPremium();break;
case'claim-hearts':await claimDaily(b);break;
case'premium':await openPremium();break;case'plan-term':selectPlan(Number(v));break;case'buy-premium':await buyPremium(b);break;case'jump-date':jumpToDate();break;case'propose-meetup':if(pinnedDate())jumpToDate();else proposeMeetup();break;case'meetup-response':confirmMeetup(b.dataset.id,v);break;
case'confirm-meetup-response':{
 if(b.disabled||!overlay.contains(b))break;
 b.disabled=true;
 try{await respondMeetup(b.dataset.id,v);if(overlay.contains(b))closeDialog()}finally{b.disabled=false}
 break;
}
case'rewards':showRewards();break;
case'feedback':page='feedback';renderFeedback();window.scrollTo(0,0);break;
case'feedback-back':page='settings';renderSettings();window.scrollTo(0,0);break;
case'settings':if(!user||!profile||editing)break;
 settingsOrigin=page;viewRequest++;stopPoll();page='settings';renderSettings(false);window.scrollTo(0,0);
 void fetchQuota(true);
 break;case'open-login':renderLogin();break;
case'welcome':renderAuth();break;
case'signup-back':if(!setupBusy&&!photoBusy){signupPage--;error('');syncSignupPage();window.scrollTo(0,0)}break;
case'start-signup':renderPhilosophy();break;
case'agree-philosophy':startSignup();break;
case'philosophy-back':renderPhilosophy();break;case'exit-setup':if(setupBusy)break;if(signupOpen&&!user){signupOpen=false;credentials={email:'',password:'',consent:false};draft=null;renderAuth();window.scrollTo(0,0)}else if(user&&!profile)await logout();break;case'legal':legal(v);break;case'safety':safetyMenu();break;case'block':dialog(`<h2>Block ${E(safetyTarget.name)}?</h2><p>You will no longer see each other in discovery or be able to chat. Existing matches and messages are removed.</p><div class="dialog-actions"><button class="btn secondary full" data-action="close-dialog">Cancel</button><button class="btn full" data-action="confirm-block">Block account</button></div>`);break;case'confirm-block':b.disabled=true;try{await blockPerson()}finally{b.disabled=false}break;case'blocked':await blockedList();break;case'unblock':await rpc('unblock_person',{target_id:v});await blockedList();break;case'report':dialog(`<h2>Report ${E(safetyTarget.name)}</h2><p>Your report is sent to the moderation queue.</p><form id="report-form"><div class="field"><label for="reason">Reason</label><select id="reason" name="reason" required><option value="" disabled selected>Select a reason</option>${reasonOptions.map(x=>`<option>${E(x)}</option>`).join('')}</select></div><div class="field"><label for="details">Details (optional)</label><textarea id="details" name="details" maxlength="2000"></textarea></div><div class="dialog-actions"><button type="button" class="btn secondary full" data-action="close-dialog">Cancel</button><button class="btn full" type="submit">Submit report</button></div></form>`);break;case'delete-account':dialog(`<h2>Permanently delete your account?</h2><p>Your profile, photos, matches, messages, meetup proposals and login will be deleted. This cannot be undone. Safety reports may be retained where necessary.</p>${review?'<p class="small muted">Disabled for review account</p>':''}<form id="delete-form"><div class="field"><label for="delete-password">Confirm password</label><input id="delete-password" ${review?'disabled':''} name="password" type="password" required autocomplete="current-password"></div><label class="consent"><input type="checkbox" ${review?'disabled':''} required> I understand this action is permanent.</label><div class="dialog-actions"><button type="button" class="btn secondary full" data-action="close-dialog">Cancel</button><button class="btn full" type="submit" ${review?'disabled':''}>Delete my account</button></div></form>`);break;case'password':if(review){toast('The shared reviewer password cannot be changed.');break}dialog(`<h2>Change password</h2><form id="password-form"><div class="field"><label for="old-password">Current password</label><input id="old-password" name="old" type="password" autocomplete="current-password" required></div><div class="field"><label for="new-password">New password</label><input id="new-password" name="new" type="password" autocomplete="new-password" minlength="8" required></div><div class="dialog-actions"><button type="button" class="btn secondary full" data-action="close-dialog">Cancel</button><button class="btn full" type="submit">Update password</button></div></form>`);break;case'auth-tab':authTab=v;renderAuth();break;case'push-toggle':b.disabled=true;try{await syncDevice(pushDevice()?'disable':'enable');if(page==='settings'&&user)renderSettings()}finally{b.disabled=false}break;case'logout':await logout();break;case'choice':setDraft(b.dataset.field,v);b.closest('.choice').querySelectorAll('button').forEach(el=>{const active=el===b;el.classList.toggle('selected',active);el.setAttribute('aria-pressed',String(active))});break;case'photo':if(setupBusy||photoBusy)break;photoSlot=+b.dataset.index;document.getElementById('photo-input').click();break;case'location':filterDialog();break;case'clear-location':{
 const form=b.closest('#location-form');
 if(!form){await applyFilters();break}
 form.elements.radius.value=radii.length-1;
 form.elements.min_age.value=18;form.elements.max_age.value=100;form.oninput();break;
}case'nav':
 if(b.closest('.nav')){activateNav(v);break}
 await navigate(v);break;

case'edit':editOrigin=page;closeDialog();page='edit';editing=true;draft=structuredClone(profile);step=0;renderSetup();window.scrollTo(0,0);break;case'cancel-edit':if(setupBusy)break;editing=false;draft=structuredClone(profile);if(editOrigin==='profile'){await navigate('profile');break}page='settings';renderSettings();window.scrollTo(0,0);break;case'refresh-passes':case'refresh':{
 const owner=user?.id;
 if(b.getAttribute('aria-busy')==='true')break;
 const label=b.textContent;
 b.setAttribute('aria-busy','true');
 if(a==='refresh'){b.disabled=true;b.textContent='Checking…'}
 try{
  if(a==='refresh-passes'){if(page!=='discover')break;await Promise.all([...pendingPasses]);if(page!=='discover'||owner!==user?.id)break;await rpc('reset_discovery_passes');tabState.delete('discover');}
  if(page!=='discover'||!user||user.id!==owner||editing)return;
  await loadCandidates();
  if(page==='discover'&&user?.id===owner&&!editing){
   if(a==='refresh-passes'&&b.isConnected&&b.closest('.caught')&&!candidates.length&&profile?.moderation_status==='approved'){
    toast('No passed profiles to show right now.');
   }else{renderDiscover();window.scrollTo(0,0)}
  }
 }
 finally{
  b.removeAttribute('aria-busy');
  if(a==='refresh'){b.disabled=false;b.textContent=label}
 }break}case'close-dialog':closeDialog();break;case'match-chat':afterMatch=null;closeDialog();const opening=navigate('matches');if(!matches.some(m=>m.id===v))await opening;await openMatch(v);break;case'view-match':viewMatchProfile();break;
case'more-likes':likesShown+=20;renderDiscover();break;
case'invite-friends':{
 const url='https://fooddate.app/';
 try{if(nativeApp)await window.flutter_inappwebview.callHandler('inviteFriends');
 else if(navigator.share)await navigator.share({title:'FoodDate',text:'Join me on FoodDate!',url});
 else {await navigator.clipboard.writeText(url);b.textContent='Link copied'}}
 catch(err){if(err.name!=='AbortError')b.textContent=url}break}
case'retry-reveal':case'confirm-unlock':{
 if(page!=='likes'||b.disabled||!candidates.some(p=>p.locked&&String(p.id)===v))break;
 const retry=b.dataset.action==='retry-reveal';
 if(!retry&&quota&&!quota.unlimited_likes&&quota.balance<1){await openPremium();break}
 const owner=user.id,seq=navSequence;
 const current=()=>owner===user?.id&&seq===navSequence&&page==='likes'&&b.isConnected;
 b.disabled=true;b.setAttribute('aria-busy','true');
 try{
  if(!retry){
  const result=await rpc('reveal_like',{person:v});
  if(owner!==user?.id)return;
  quotaRequest++;quota=result;
  b.dataset.action='retry-reveal';
  }
  // Invalidate cached rows without cancelling the active Likes view.
  tabState.delete('discover');tabState.delete('likes');syncWallet();
  if(!current())return;
  try{await loadLikes()}catch{
   if(!current())return;
   await loadLikes();
  }
  if(!current())return;
  candidateIndex=-1;photoIndex=0;renderDiscover(true);
 }catch(err){
  if(current()){
   if(/Insufficient balance/i.test(err.message))await openPremium();
   else if(b.dataset.action==='retry-reveal'){
    b.setAttribute('aria-label','Reload unlocked profile');
    b.textContent='Tap to reload';
   }else b.setAttribute('aria-label','Try unlocking again');
  }
 }finally{b.disabled=false;b.removeAttribute('aria-busy')}
 break}
case'open-like':if(!candidates[+v]?.locked&&!loading&&page==='likes'&&likesExpiry>Date.now()&&candidates[+v]){candidateIndex=+v;photoIndex=0;renderDiscover();window.scrollTo(0,0)}break;
case'back-likes':if(!loading){candidateIndex=-1;renderDiscover();window.scrollTo(0,0)}break;
case'match-profile':viewMatchProfile(v);break;
case'open-date':await openMatch(v);
 if(currentMatch===v)document.getElementById('invitation-'+b.dataset.invitation)?.scrollIntoView({block:'center',behavior:'instant'});
 break;case'open-match':await openMatch(v);
 if(b.hasAttribute('data-invitation'))requestAnimationFrame(()=>{if(currentMatch===v)jumpToDate()});
 break;case'close-chat':currentMatch=null;generation++;messages=[];renderMatches();
 await loadMatches().catch(()=>{});if(page==='matches'&&!currentMatch)renderMatches();break;case'unmatch':dialog(`<h2>Remove this match?</h2><p>This permanently deletes the chat for both of you. You may see each other in Discover again.</p><div class="dialog-actions"><button class="btn secondary full" data-action="close-dialog">Cancel</button><button class="btn full" data-action="confirm-unmatch">Remove match</button></div>`);break;case'confirm-unmatch':b.disabled=true;try{await removeMatch()}finally{b.disabled=false}break}}catch(err){error(err.message||'Something went wrong.')}});
document.addEventListener('submit',async e=>{e.preventDefault();const form=e.target;const btn=form.querySelector('button[type=submit]');if(btn?.disabled)return;if(btn)btn.disabled=true;try{if(form.id==='apple-code-form'&&!nativeApp){
 const code=form.querySelector('input').value.trim();
 if(/^[a-zA-Z0-9]{1,64}$/.test(code))location.assign('https://apps.apple.com/redeem?ctx=offercodes&id=6850673489&code='+encodeURIComponent(code));
 return;
 }else if(form.id==='request-reset')await requestReset(form);else if(form.id==='finish-reset')await finishReset(form);else if(form.id==='feedback-form'){await sendFeedback(form)}else if(form.id==='location-form'){await applyFilters(form)}else if(form.id==='setup-form'){if(setupBusy||photoBusy){error('Please finish adding your photo first.');return}const invalid=validateSetup();
 if(!editing){
  const sections=[...form.querySelectorAll(':scope > .setup-section')];
  const field=invalid&&form.querySelector(invalid[1]);
  const index=field?sections.findIndex(section=>section.contains(field)):-1;
  const problem=index<0?sections.length-1:index;
  if(invalid&&problem<=signupPage){
   signupPage=problem;syncSignupPage();setupError(...invalid);return;
  }
  if(signupPage<sections.length-1){
   document.activeElement?.blur();signupPage++;error('');syncSignupPage();window.scrollTo(0,0);return;
  }
  finishLoginInput(form);
 }
 if(invalid){setupError(...invalid);return}error('');setupBusy=true;try{if(editing){
 const save=form.querySelector('.setup-submit');
 form.inert=true;save.textContent='Saving…';
 try{await saveProfile();toast('Profile saved.')}
 finally{form.inert=false;save.textContent='Save changes'}
}else if(signupOpen&&!user)await createAccount();else await saveProfile();window.scrollTo(0,0)}finally{setupBusy=false}}else if(form.id==='auth-form'){
 const label=btn.textContent;
 btn.textContent='Logging in…';
 form.querySelector('#notice').textContent='';
 try{await authSubmit(form)}finally{btn.textContent=label}
}else if(form.id==='meetup-form'){await submitMeetup(form)}else if(form.id==='delete-form'){await deleteAccount(String(new FormData(form).get('password')||''))}else if(form.id==='report-form'){const f=new FormData(form);const r={target_id:safetyTarget.id,reason:String(f.get('reason')),details:String(f.get('details')),related_match:page==='matches'?currentMatch:null};await rpc('report_person',r);dialog(`<h2>Report ${'submitted'}</h2><p>${review?'Demo only. No report was sent.':'Your report is in the moderation queue.'} You can also block this member.</p><button class="btn full" data-action="block">Block member</button><button class="btn secondary full" data-action="close-dialog">Close</button>`)}else if(form.id==='password-form'){if(review)throw Error('Reviewer password is fixed.');const f=new FormData(form),old=String(f.get('old')),next=String(f.get('new'));{const {error:e}=await db.auth.signInWithPassword({email:user.email,password:old});if(e)throw Error('Incorrect current password.');const {error:err}=await db.auth.updateUser({password:next});if(err)throw err}closeDialog();toast('Password updated.')}else if(form.id==='chat-form'){const body=String(new FormData(form).get('message')).trim();const id=currentMatch;if(!body||!id||form.dataset.chat!==id)return;if(review)review.send({match_id:id,body});else{const {error:e}=await db.from('messages').insert({match_id:id,sender:user.id,body});if(e)throw e}
 const sent=matches.find(m=>m.id===id);
 if(sent){sent.last=body;matches=[sent,...matches.filter(m=>m!==sent)]}
 form.reset();if(currentMatch===id){await loadMessages(id);renderMessages(true)}}}catch(err){error(err.message||'Something went wrong.')}finally{if(btn)btn.disabled=false}});
let authSubscription;
function sessionEnded(){
 recoveryOwner=null;
 if(!user||review)return;
 clearTabs();stopPoll();clearAlerts();viewRequest++;matchRequest++;afterMatch=null;
 closeDialog();clearPending();photoLinks.clear();warmPhotos.clear();
 user=profile=draft=quota=currentMatch=safetyTarget=null;
 matches=[];messages=[];meetups=[];plannedDates=[];candidates=[];
 incomingTotal=likesExpiry=candidateIndex=photoIndex=0;
 loading=editing=signupOpen=checkoutReady=false;
 credentials={email:'',password:'',consent:false};
 page='discover';usageCommand('off');renderAuth();window.scrollTo(0,0);
}
function watchSession(client){
 authSubscription?.unsubscribe();
 authSubscription=client.auth.onAuthStateChange((event,session)=>{
  if(event==='PASSWORD_RECOVERY'&&db===client&&session)recoveryOwner=session.user.id;
  if(event==='SIGNED_OUT'&&db===client)sessionEnded();
 }).data.subscription;
}
let initAttempt=0;
async function init(){
 const callback=new URLSearchParams(location.hash.slice(1));
 const reset=callback.get('type')==='recovery'&&callback.has('access_token');
 const expired=callback.get('error_code')==='otp_expired';
 try{{const sdk='https://esm.sh/@supabase/supabase-js@2';const {createClient}=await Promise.race([import(initAttempt++?sdk+'?retry='+initAttempt:sdk),new Promise((_,reject)=>setTimeout(()=>reject(Error('Network timeout')),12000))]);db=createClient(SUPABASE_URL,SUPABASE_KEY,{auth:{persistSession:true,autoRefreshToken:true}});watchSession(db);const {data,error:e}=await db.auth.getSession();if(e&&e.status!==401&&!['session_not_found','refresh_token_not_found','refresh_token_already_used'].includes(e.code))throw e;user=data.session?.user||null}if(expired&&!user){history.replaceState(null,'',location.pathname);renderAuth();error('This email link has expired. Request a new link.');return}
 if(user&&(reset||recoveryOwner===user.id)){showRecovery();return}
 if(user){await loadProfile();await handleReturn().catch(()=>toast('Check Settings for your current plan.'))}else{const saved=reviewTab();if(saved)await openReviewTab(saved);else renderAuth()} }catch(e){
 stopPoll();user=null;profile=null;
 root.innerHTML='<main class="auth"><section class="status-panel" role="alert"><h2>FoodDate couldn’t load</h2><p>Check your connection and try again.</p><button class="btn" data-action="retry-init">Try again</button></section></main>';
}}init();
</script></body></html>
''';
