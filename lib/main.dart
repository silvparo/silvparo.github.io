import 'dart:convert';

import 'package:share_plus/share_plus.dart';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

void main() => runApp(
  MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'FoodDate',
    home: Scaffold(backgroundColor: Colors.white, body: const _AppView()),
  ),
);

// Generate the mobile page from the same source used for GitHub Pages.
// Use a local asset origin, never the production website's cookies.
const mobileNotice =
    'Use the same FoodDate account on mobile and web to keep your matches and likes in sync.';

Future<String> mobilePage() async {
  final icon = await rootBundle.loadString('web/favicon.svg');
  final inlineIcon =
      'data:image/svg+xml;base64,${base64Encode(utf8.encode(icon))}';
  return foodDatePage
      // The native splash stays visible until the first usable screen paints.
      .replaceFirst(RegExp(r'<div class="launch-icon">.*?</div>'), '')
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
      .replaceFirst('<html lang="en">', '<html lang="en" class="native-app">');
}

class _AppView extends StatefulWidget {
  const _AppView();
  @override
  State<_AppView> createState() => _AppViewState();
}

class _AppViewState extends State<_AppView> {
  late final Future<String> page = mobilePage();
  static const splash = AssetImage('web/android-chrome-512x512.png');
  bool loading = true;
  bool failed = false;
  bool preparing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (preparing) return;
    preparing = true;
    final binding = WidgetsBinding.instance;
    binding.deferFirstFrame();
    precacheImage(splash, context).whenComplete(binding.allowFirstFrame);
  }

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
        const logo = root.querySelector('.auth-brand img');
        if (logo) await logo.decode().catch(() => {});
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
              child: InAppWebView(
                initialData: InAppWebViewInitialData(
                  data: snapshot.requireData,
                  baseUrl: WebUri('https://appassets.androidplatform.net/'),
                ),
                initialSettings: InAppWebViewSettings(
                  allowFileAccess: false,
                  verticalScrollBarEnabled: false,
                  horizontalScrollBarEnabled: false,
                  disallowOverScroll: true,
                  overScrollMode: OverScrollMode.NEVER,
                  supportZoom: false,
                  builtInZoomControls: false,
                  ignoresViewportScaleLimits: false,
                  minimumZoomScale: 1,
                  maximumZoomScale: 1,
                ),
                onWebViewCreated: (controller) {
                  controller.addJavaScriptHandler(
                    handlerName: 'fooddateStory',
                    callback: (JavaScriptHandlerFunctionData call) async {
                      if (!_storyCall(call) || !mounted) return false;
                      final data = call.args.first as String;
                      if (!data.startsWith('iVBORw0KGgo') ||
                          data.length > 14000000) {
                        return false;
                      }
                      final size = MediaQuery.sizeOf(context);
                      final result = await SharePlus.instance.share(
                        ShareParams(
                          files: [
                            XFile.fromData(
                              base64Decode(data),
                              mimeType: 'image/png',
                            ),
                          ],
                          fileNameOverrides: ['FoodDate.png'],
                          sharePositionOrigin: Rect.fromLTWH(
                            size.width / 2,
                            size.height / 2,
                            1,
                            1,
                          ),
                        ),
                      );
                      return result.status != ShareResultStatus.unavailable;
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
          if (loading)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.white,
                child: Center(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0, end: 1),
                    duration: const Duration(milliseconds: 260),
                    builder: (context, t, child) => Transform.scale(
                      scale: MediaQuery.disableAnimationsOf(context)
                          ? 1
                          : 1 + .14 * (1 - (2 * t - 1).abs()),
                      child: child,
                    ),
                    child: const Image(
                      image: splash,
                      width: 112,
                      height: 112,
                      fit: BoxFit.contain,
                      alignment: Alignment.center,
                      semanticLabel: 'FoodDate',
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

// Shared FoodDate interface. Generate the static website with tool/package_web.sh.
bool _storyCall(JavaScriptHandlerFunctionData call) =>
    call.isMainFrame &&
    call.origin.scheme == 'https' &&
    call.origin.host == 'appassets.androidplatform.net' &&
    call.args.length == 1 &&
    call.args.first is String;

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
    'discover likes matches profile settings edit pass date location clear-location refresh refresh-passes photo-next photo-prev photo make-main choice open-like more-likes back-likes match-chat match-profile open-match close-chat view-match toggle-pin open-date jump-date propose-meetup meetup-response starter premium plan-term buy-premium legal safety blocked block unblock report unmatch confirm-block confirm-unmatch push-toggle password delete-account logout cancel-edit close-dialog submit-setup submit-location submit-chat submit-meetup submit-feedback submit-report submit-password submit-delete field option link button backdrop surface feedback feedback-back';
const foodDatePage =
    r'''
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><meta name="theme-color" content="#ffffff">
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
:root{--bg:#fbf8f3;--paper:#fffdf9;--ink:#26221e;--muted:#827970;--line:#e9e1d7;--red:#b83c2e;--redlight:#f8e5df;--green:#35654b;--greenlight:#e9efe6;--shadow:0 16px 55px #3b2a1710;--r:20px}*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font-family:Arial,Helvetica,sans-serif;-webkit-font-smoothing:antialiased}button,input,select,textarea{font:inherit}button{cursor:pointer}button:disabled{cursor:not-allowed}button:focus-visible,a:focus-visible,input:is([type=checkbox],[type=range],[type=radio]):focus-visible{outline:2px solid var(--red);outline-offset:3px}button{border:0}a{color:inherit}h1,h2,h3,p{margin:0}h1,h2,h3{letter-spacing:-.045em}h1{font-size:clamp(34px,6vw,53px);line-height:1.03}h2{font-size:29px;line-height:1.1}h3{font-size:19px}p{line-height:1.5}.muted{color:var(--muted)}.small{font-size:13px}.eyebrow{font-size:11px;text-transform:uppercase;letter-spacing:.13em;font-weight:700;color:var(--red)}.logo{font-size:34px;font-weight:800;letter-spacing:-.09em;color:var(--red);line-height:1;text-decoration:none;white-space:nowrap}.logo span{color:var(--ink)}.top{height:76px;padding:0 max(24px,calc((100vw - 1120px)/2));display:flex;align-items:center;justify-content:space-between;border-bottom:1px solid var(--line);background:var(--bg);position:sticky;top:0;z-index:10}.top .logo{font-size:30px}.nav{display:flex;gap:5px}.nav button{background:transparent;color:var(--muted);padding:12px 17px;border-radius:12px;font-size:14px;display:flex;align-items:center;gap:7px}.nav button.active{background:var(--redlight);color:var(--red);font-weight:700}.nav svg,.icon svg{width:21px;height:21px;stroke:currentColor;fill:none;stroke-width:1.7;stroke-linecap:round;stroke-linejoin:round}.btn{background:var(--red);color:#fff;padding:15px 20px;border-radius:12px;font-weight:700;min-height:50px;display:inline-flex;align-items:center;justify-content:center;gap:8px}.btn.secondary{background:var(--paper);color:var(--ink);border:1px solid var(--line)}.btn.ghost{background:transparent;color:var(--red);padding:10px;min-height:0}.btn.full{width:100%}.field{display:grid;gap:8px;margin:0 0 17px}.field label,.field-label{font-weight:700;font-size:13px}.field input,.field select,.field textarea,.input{width:100%;background:var(--paper);border:1px solid var(--line);border-radius:12px;padding:14px;color:var(--ink);min-height:49px}.grid2{display:grid;grid-template-columns:1fr 1fr;gap:12px}.notice{border:1px solid #e8bcb0;background:var(--redlight);color:#8b2d20;padding:12px 14px;border-radius:12px;font-size:13px;margin:12px 0}.notice:empty{display:none}.auth{min-height:100dvh;display:grid;grid-template-columns:1fr 1fr}.auth-side{background:#ead8c5;display:flex;flex-direction:column;justify-content:space-between;padding:clamp(30px,6vw,84px);position:relative;overflow:hidden}.auth-side:before{content:"";position:absolute;width:440px;height:440px;border:1px solid #b83c2e33;border-radius:50%;right:-180px;top:-150px;box-shadow:0 0 0 36px #b83c2e0b,0 0 0 76px #b83c2e08;pointer-events:none}.auth-illustration{width:100%;max-width:420px;align-self:center;margin:25px 0}.auth-copy{max-width:460px;position:relative}.auth-copy p{margin-top:16px;color:#625348;font-size:17px;max-width:340px}.auth-main{display:grid;place-items:center;padding:36px 24px}.auth-box{width:100%;max-width:390px}.auth-box h2{margin:12px 0 8px;font-size:36px}.auth-box>p{margin-bottom:26px}.tabs{display:flex;background:#eee7df;padding:4px;border-radius:12px;margin:20px 0}.tabs button{width:50%;padding:11px;border-radius:9px;background:transparent;color:var(--muted);font-weight:700}.tabs button.active{background:var(--paper);color:var(--ink);box-shadow:0 1px 5px #00000009}.auth-note{text-align:center;margin-top:17px;font-size:12px;color:var(--muted)}.mobile-logo{display:none}.setup{max-width:720px;margin:auto;padding:35px 24px 120px}.setup-header{display:flex;justify-content:space-between;align-items:center;margin-bottom:22px}.progress{display:flex;gap:6px;margin-bottom:30px}.progress i{height:4px;flex:1;border-radius:4px;background:var(--line)}.progress i.on{background:var(--red)}.setup h1{font-size:36px;margin:8px 0 10px}.setup .intro{margin-bottom:28px;color:var(--muted)}.setup-footer{position:fixed;bottom:0;left:0;right:0;padding:13px 24px calc(13px + env(safe-area-inset-bottom));background:var(--bg);border-top:0;z-index:12}.setup-footer-inner{max-width:672px;margin:auto;display:flex;gap:10px;align-items:center}.setup-footer .btn:last-child{flex:1}.photos{display:grid;grid-template-columns:repeat(3,1fr);gap:10px;margin-bottom:24px}.photo-slot{aspect-ratio:4/5;border:1px dashed #c9bbae;border-radius:15px;position:relative;overflow:hidden;background:#f1ebe2;display:flex;align-items:center;justify-content:center;color:var(--muted);flex-direction:column;gap:7px;font-size:12px;cursor:pointer}.photo-slot img{width:100%;height:100%;object-fit:cover}.photo-slot .replace-photo{position:absolute;top:6px;right:6px;border-radius:20px;background:#fff;color:var(--ink);font-size:12px;padding:7px 9px;font-weight:600;z-index:2}.photo-slot .plus{font-size:28px;font-weight:300}.food-section{padding:19px 0;border-bottom:1px solid var(--line)}.food-section h3{margin-bottom:12px;font-size:17px;letter-spacing:-.02em}.chips{display:flex;flex-wrap:wrap;gap:8px}.chip{border:1px solid var(--line);border-radius:100px;background:var(--paper);color:var(--ink);font-size:13px;padding:9px 13px;white-space:normal;overflow-wrap:anywhere;max-width:100%;display:inline-flex;align-items:center;gap:6px}.chip.like{background:var(--greenlight);border-color:#b5cbb5;color:var(--green);font-weight:700}.chip.dislike{background:var(--redlight);border-color:#e6b5aa;color:var(--red);font-weight:700}.choice{display:flex;gap:8px;flex-wrap:wrap;margin-bottom:18px}.choice button{border:1px solid var(--line);border-radius:12px;padding:13px 15px;background:var(--paper);color:var(--ink);text-align:left}.choice button.selected{border-color:var(--red);background:var(--redlight);color:var(--red);font-weight:700}.custom{display:flex;gap:8px;margin-top:16px}.custom .input{flex:1;min-width:0}.app{max-width:1120px;margin:auto;padding:36px 24px 100px}.app-heading{display:flex;justify-content:space-between;align-items:end;gap:10px;margin-bottom:25px}.app-heading h1{font-size:38px}.discover-layout{display:grid;grid-template-columns:minmax(0,480px) minmax(0,300px);gap:36px;justify-content:center;align-items:start}.side-info{padding:24px;background:#f1ebe2;border-radius:var(--r);margin-top:0}.side-info h3{margin:9px 0}.side-info p{font-size:14px;color:var(--muted)}.side-info .rule{border-top:1px solid #ded3c6;margin:20px 0}.profile-card{background:var(--paper);border:1px solid var(--line);border-radius:24px;overflow:hidden;box-shadow:var(--shadow);touch-action:pan-y;position:relative;transition:transform .17s,opacity .17s}.profile-photo{height:clamp(240px,38vh,350px);position:relative;overflow:hidden;background:#e3c8b4;display:grid;place-items:center}.profile-photo img{width:100%;height:100%;object-fit:cover;object-position:center 36%;position:absolute;inset:0}.avatar-fallback{font-size:70px;color:#fff8;position:absolute;font-weight:700}.photo-dots{position:absolute;top:14px;left:14px;right:14px;display:flex;gap:5px;z-index:2}.photo-dots button{height:4px;background:#ffffff66;flex:1;padding:0;border-radius:4px}.photo-dots button.on{background:white}
.profile-body{padding:23px}.person-title{display:flex;justify-content:space-between;gap:8px;align-items:start}.person-title h2{font-size:31px}.location{font-size:13px;color:var(--muted);margin-top:6px}.compat{color:var(--green);background:var(--greenlight);font-size:12px;padding:8px 10px;border-radius:9px;white-space:nowrap;font-weight:700}.food-profile{margin-top:21px}.food-profile h3{font-size:14px;letter-spacing:0;margin-bottom:9px}.food-profile .chip{font-size:12px;padding:7px 10px}.food-profile .chip.shared{outline:1px solid #8eaf91}.pay{padding:14px 0 0;border-top:1px solid var(--line);margin-top:19px;font-size:13px;display:flex;align-items:center;justify-content:space-between;gap:10px}.pay strong{text-align:right}.swipe-actions .btn{flex:1;border-radius:14px;min-height:55px}.swipe-actions .btn.secondary{color:var(--muted)}.empty{text-align:center;border:1px dashed var(--line);border-radius:20px;background:var(--paper);padding:48px 25px}.empty .big{font-size:40px;margin-bottom:16px}.empty p{font-size:14px;color:var(--muted);margin:10px auto 20px;max-width:350px}.match-layout{display:grid;grid-template-columns:310px minmax(0,1fr);border:1px solid var(--line);background:var(--paper);border-radius:20px;overflow:hidden;min-height:560px;height:min(70vh,760px)}.match-list{border-right:1px solid var(--line);overflow:auto}.match-list-title{padding:20px;font-size:13px;color:var(--muted);font-weight:700}.match-row{display:flex;width:100%;text-align:left;background:transparent;border-bottom:1px solid var(--line);padding:15px;align-items:center;gap:12px;color:var(--ink)}.match-row.active{background:var(--redlight)}.avatar{width:52px;height:52px;flex-shrink:0;border-radius:50%;background:#d9bcaa;display:grid;place-items:center;overflow:hidden;color:white;font-weight:700}.avatar img{height:100%;width:100%;object-fit:cover}.match-row .meta{min-width:0;flex:1}.match-row .meta p{white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-size:12px;color:var(--muted);margin-top:4px}.chat{display:flex;flex-direction:column;min-width:0;min-height:0}.chat-head{display:flex;align-items:center;padding:14px 18px;border-bottom:1px solid var(--line);gap:12px}.chat-head .avatar{width:42px;height:42px}.chat-head .chat-name{flex:1}.chat-head .btn{font-size:12px;min-height:0;padding:9px}.chat-body{flex:1;min-height:0;overflow:auto;display:flex;flex-direction:column;gap:10px;padding:22px}.chat-body .starter{color:var(--muted);text-align:center;font-size:13px;padding:16px 5px}.bubble{max-width:82%;align-self:flex-start;border-radius:15px 15px 15px 4px;background:#eee7df;padding:11px 14px;font-size:14px;line-height:1.4;overflow-wrap:anywhere;white-space:pre-wrap}.bubble.mine{align-self:flex-end;color:white;background:var(--red);border-radius:15px 15px 4px 15px}.bubble time{display:block;font-size:10px;opacity:.65;margin-top:4px;text-align:right}.chat-form{padding:14px;display:flex;gap:8px;border-top:0}.chat-form .input{min-width:0;flex:1}.chat-form .btn{padding:0 15px}.back-chat{display:none}.chat-placeholder{margin:auto;text-align:center;padding:25px;color:var(--muted)}.my-profile{max-width:560px;margin:auto}.my-profile .btn{margin-top:14px}.dialog-bg{position:fixed;inset:0;background:#2b211b77;z-index:40;display:grid;place-items:center;padding:24px}.dialog{background:var(--paper);border-radius:24px;padding:29px;text-align:center;max-width:400px;width:100%;box-shadow:var(--shadow)}.dialog .avatar{width:86px;height:86px;margin:0 auto 17px}.dialog h2{margin-bottom:10px}.dialog p{color:var(--muted);margin-bottom:23px}.dialog .btn+.btn{margin-top:8px}.toast{position:fixed;left:50%;bottom:90px;transform:translateX(-50%);background:var(--ink);color:white;border-radius:12px;padding:12px 17px;z-index:60;max-width:90%;font-size:13px;box-shadow:var(--shadow)}.loading{text-align:center;padding:60px;color:var(--muted)}.footer-note{text-align:center;color:var(--muted);font-size:11px;margin-top:23px}.brand-mobile{display:none}
@media(max-width:760px){.auth{display:block}.auth-side{padding:26px 24px 20px;min-height:0}.auth-side .logo{font-size:32px}.auth-illustration{display:none}.auth-copy{margin-top:32px}.auth-copy h1{font-size:36px;max-width:360px}.auth-copy p{font-size:14px;margin-top:10px}.auth-main{padding:28px 24px 40px}.auth-box h2{font-size:28px}.auth-box>p{margin-bottom:16px}.tabs{margin:14px 0 20px}.top{height:62px;padding:0 19px}.nav{position:fixed;bottom:0;left:0;right:0;z-index:20;background:var(--paper);border-top:1px solid var(--line);padding:5px 14px calc(5px + env(safe-area-inset-bottom));justify-content:space-around}.nav button{flex:1;flex-direction:column;gap:4px;font-size:11px;padding:8px 5px}.nav svg{width:23px;height:23px}.app{padding:24px 16px 100px}.app-heading{margin-bottom:19px}.app-heading h1{font-size:31px}.discover-layout{display:block;max-width:480px;margin:auto}.side-info{display:none}.profile-photo{height:clamp(235px,36vh,330px)}.profile-body{padding:19px}.person-title h2{font-size:28px}.food-profile{margin-top:17px}.setup{padding:24px 19px 110px}.setup h1{font-size:32px}.setup-footer{padding-left:19px;padding-right:19px}.match-layout{display:block;min-height:0;height:auto;border-radius:15px}.match-list{border:0}.chat{display:none}.match-layout.open .match-list{display:none}.match-layout.open .chat{display:flex;height:calc(100dvh - 224px);min-height:300px}.back-chat{display:block;background:transparent;color:var(--red);font-size:24px;padding:5px}.chat-head{padding:10px}.chat-body{padding:15px}.chat-head .btn{padding:7px;font-size:11px}.app-heading .small{display:none}.grid2{gap:10px}.compat{font-size:11px}}@media(max-width:350px){.grid2{grid-template-columns:1fr}.person-title{flex-wrap:wrap}.setup .photos{gap:6px}.chat-head .avatar{display:none}}

/* FoodDate identity — crisp typography, white space, one signature red. */
:root{--bg:#fff;--paper:#fff;--ink:#171717;--muted:#686868;--line:#e5e5e5;--red:#d92539;--redlight:#fff0f2;--green:#176443;--greenlight:#edf7f0;--shadow:none;--r:10px}
body{font-family:Helvetica,Arial,sans-serif}h1,h2,h3{letter-spacing:-.035em;font-weight:700}.eyebrow{letter-spacing:.03em;color:var(--muted);font-size:12px;text-transform:none;font-weight:500}.logo{font-family:Helvetica,Arial,sans-serif;font-weight:800;letter-spacing:-.075em;color:var(--ink);font-size:32px}.logo .brand-dot{color:var(--red)}
.auth{min-height:100dvh;display:grid;grid-template-columns:1fr;place-items:center;background:white}.auth-main{padding:48px 24px;width:100%;display:grid;place-items:center}.auth-box{max-width:368px;width:100%}.auth-brand{text-align:center;margin-bottom:42px}.auth-brand .logo{font-size:68px;display:inline-block}.auth-brand p{font-size:16px;color:var(--muted);margin-top:9px;letter-spacing:0}.auth-box .tabs{margin:0 0 26px}.auth-box .field{gap:8px;margin-bottom:16px}.auth-box .auth-note{margin:18px 0 0;font-size:11px;line-height:1.5}.auth-box .btn.secondary{border-color:var(--line)}
.tabs{background:transparent;padding:0;gap:0;border-radius:0;border-bottom:1px solid var(--line);margin:18px 0 24px}.tabs button{background:transparent;border-bottom:2px solid transparent;border-radius:0;color:var(--muted);padding:14px 5px;font-weight:600}.tabs button.active{background:transparent;border-color:var(--red);color:var(--red);box-shadow:none}
.btn{border-radius:7px;min-height:52px;font-weight:600}@media(hover:hover) and (pointer:fine){.btn:hover:not(:disabled){filter:brightness(.96)}}.btn.secondary{background:#fff;border:1px solid #d9d9d9}.btn.ghost{background:transparent}.field label,.field-label{font-weight:600;font-size:13px}.field input,.field select,.field textarea,.input{border-radius:7px;padding:14px;background:#fff;min-height:52px}.field input::placeholder,.input::placeholder{color:#989898}.notice{border-radius:7px}
.top{height:68px;background:#fff;padding:0 max(28px,calc((100vw - 1080px)/2));display:grid;grid-template-columns:1fr auto 1fr;gap:20px}.top .logo{font-size:32px;justify-self:start}.top>.btn,.top>span:last-child:not(.logo){justify-self:end}.top>.btn{grid-column:3}.nav{gap:24px;height:100%;align-items:stretch}.nav button{padding:0 4px;border-radius:0;border-bottom:2px solid transparent;font-size:14px;font-weight:500;gap:8px}.nav button.active{background:none;border-bottom-color:var(--red);color:var(--red);font-weight:600}
.setup{max-width:660px;padding-top:40px}.setup h1{font-size:36px;line-height:1.1}.setup .intro{font-size:14px}.progress{gap:4px;margin-bottom:34px}.progress i{height:3px;border-radius:0}.setup-footer-inner{max-width:612px}.photo-slot{background:#fafafa;border-color:#d4d4d4;border-radius:8px}.choice button{border-radius:7px}.choice button.selected{border-color:var(--red);color:var(--red);background:var(--redlight)}.food-section{padding:22px 0}.food-section h3{font-size:16px;letter-spacing:0}.chip{border-radius:5px;border-color:#e0e0e0;background:#fff;font-size:14px;padding:10px 12px}.chip.like{background:#f2f8f4;border-color:#cbe2d3;color:var(--green);font-weight:500}.chip.dislike{background:#fff3f4;border-color:#f1cbd0;color:#ab2734;font-weight:500}.food-profile .chip.shared{background:var(--green);border-color:var(--green);color:white;outline:none}.food-profile .chip{font-size:13px;padding:8px 11px}
.app{max-width:1080px;padding:36px 24px 80px}.app-heading{max-width:900px;margin:0 auto 24px;align-items:center}.app-heading h1{font-size:32px}.discover-layout{display:block;max-width:900px;margin:auto}.profile-card{display:grid;grid-template-columns:minmax(0,0.92fr) minmax(0,1.08fr);border:1px solid var(--line);border-radius:10px;box-shadow:none;overflow:hidden}.profile-photo{height:100%;min-height:410px;background:#ededed}.profile-photo img{object-position:center 40%}.avatar-fallback{color:#a0a0a0}.profile-body{padding:30px;min-width:0}.person-title{display:flex;align-items:start;flex-wrap:wrap;gap:12px}.person-title h2{font-size:33px;line-height:1.1}.location{font-size:13px;line-height:1.4}.compat{background:var(--greenlight);color:var(--green);border-radius:5px;padding:7px 9px;font-weight:600}.food-profile{margin-top:24px}.food-profile h3{font-size:14px;color:var(--ink);font-weight:600;margin-bottom:11px}.pay{font-size:13px;margin-top:24px;padding-top:17px}.swipe-actions .btn{border-radius:7px;font-size:15px;min-height:55px}.swipe-actions .btn.secondary{color:var(--ink)}.footer-note{font-size:12px;margin-top:14px}.empty,.match-layout,.dialog{border-radius:10px}.match-layout{max-width:900px;margin:auto;box-shadow:none}.match-row.active{background:var(--redlight)}.avatar{background:#efefef;color:#888}.bubble{background:#f1f1f1}.bubble.mine{background:var(--red)}.my-profile{max-width:948px}.dialog-bg{background:#0006}.toast{border-radius:7px}
@media(max-width:760px){.auth-main{padding:44px 25px}.auth-brand{margin-bottom:35px}.auth-brand .logo{font-size:60px}.top{height:62px;padding:0 20px;grid-template-columns:1fr auto;gap:12px}.top>.btn{grid-column:2}.top .logo{font-size:29px}.nav{height:auto;gap:0;border-top:1px solid var(--line);padding:0 14px env(safe-area-inset-bottom)}.nav button{padding:10px 5px 9px;border-bottom:0;border-top:2px solid transparent;gap:5px;font-size:11px}.nav button.active{border-top-color:var(--red);border-bottom:0}.app{padding:23px 16px 104px}.app-heading{margin-bottom:18px}.app-heading h1{font-size:28px}.discover-layout{max-width:480px}.profile-card{display:block}.profile-photo{height:clamp(240px,37dvh,340px);min-height:0}.profile-body{padding:19px}.person-title h2{font-size:29px}.food-profile{margin-top:20px}.pay{margin-top:19px}.swipe-actions .btn{min-height:51px}.setup{padding:26px 20px 110px}.setup h1{font-size:32px}.my-profile{max-width:512px}.match-layout.open .chat{height:calc(100dvh - 192px)}.auth-box .auth-note{font-size:11px}}
@media(max-width:350px){.auth-brand .logo{font-size:52px}.person-title{gap:7px}}
.food-textarea{resize:vertical;min-height:170px;line-height:1.6}.food-textarea::placeholder{color:#989898}.food-description{font-size:17px;line-height:1.55;white-space:pre-wrap;overflow-wrap:anywhere}

/* Refined layout and photo gallery */
:root{--red:#d92539;--line:#e7e7e7;--muted:#707070;--r:12px}
body{overflow-x:hidden} .top{height:72px} .app{max-width:1000px;padding-top:32px}.app-heading,.discover-layout,.match-layout{max-width:850px}.app-heading{margin-bottom:20px}.app-heading h1{font-size:29px;letter-spacing:-.04em}.nav button{min-height:48px}.nav button:hover{color:var(--ink)}
.profile-card{grid-template-columns:minmax(0,1fr) minmax(0,1fr);border-radius:12px;touch-action:pan-y;isolation:isolate}.profile-photo{height:100%;min-height:440px;display:block;background:#eeeeee;touch-action:pan-y;user-select:none;-webkit-user-select:none;overflow:hidden;cursor:pointer}.profile-photo:active{cursor:pointer}.photo-track{position:absolute;inset:0}.photo-slide[aria-hidden=true]{pointer-events:none}.photo-slide{position:absolute;inset:0;min-width:0;height:100%;display:grid;place-items:center;overflow:hidden}.profile-photo img{position:absolute;inset:0;object-position:center 40%;pointer-events:none;user-select:none;-webkit-user-drag:none}.photo-dots{top:0;left:0;right:0;gap:5px;padding:8px 12px 14px;background:linear-gradient(#0006,transparent);z-index:3}.photo-dots button{height:25px;position:relative;background:transparent;flex:1;min-width:0}.photo-dots button:after{content:'';position:absolute;left:0;right:0;top:10px;height:3px;border-radius:2px;background:#ffffff65}.photo-dots button.on:after{background:white}.profile-body{padding:28px;display:flex;flex-direction:column;justify-content:center;gap:0;min-height:0}.person-title h2{font-size:35px}.location{margin-top:7px}.food-profile{margin-top:0;padding:20px 0;border-top:1px solid var(--line)}.person-title{padding-bottom:23px}.food-profile h3{font-size:12px;font-weight:600;color:var(--muted);letter-spacing:0;margin-bottom:8px}.food-description{font-size:17px;line-height:1.5;white-space:pre-wrap;overflow-wrap:anywhere}.pay{margin-top:0;padding:17px 0 0;font-size:13px;line-height:1.4}.pay+.pay{margin-top:17px}.swipe-actions .btn{min-height:56px;display:flex;align-items:center;justify-content:center;gap:9px}.swipe-actions svg{width:21px;height:21px;stroke:currentColor;fill:none;stroke-width:1.8;stroke-linecap:round;stroke-linejoin:round}@media(hover:hover) and (pointer:fine){.swipe-actions .secondary:hover{background:#f5f5f5}}.footer-note{margin-top:12px}.my-profile{max-width:898px}.profile-page-actions{display:grid;grid-template-columns:1fr 1fr;gap:10px;margin-top:14px}.profile-page-actions .btn{margin:0}.food-textarea{min-height:130px;line-height:1.55}.field textarea{resize:vertical}.field input,.field textarea,.field select{font-size:16px}.setup .intro{margin-bottom:25px}.setup .field label{font-size:14px}.photo-slot{border-radius:10px}.chat-head .btn.ghost{color:var(--muted)}.chat-head .btn.ghost:hover{color:var(--red)}.chat-form .btn svg{width:21px;height:21px;stroke:currentColor;fill:none;stroke-width:1.7;stroke-linecap:round;stroke-linejoin:round}.empty{padding:42px 24px}
@media(max-width:760px){.top{height:60px;padding:0 18px}.top .logo{font-size:31px}.nav{padding:0 10px env(safe-area-inset-bottom);height:calc(62px + env(safe-area-inset-bottom));align-items:stretch}.nav button{min-height:60px}.app{padding:19px 16px calc(86px + env(safe-area-inset-bottom))}.app-heading{margin-bottom:14px}.app-heading h1{font-size:27px}.discover-layout,.my-profile{max-width:480px}.profile-card{display:block;border-radius:12px}.profile-photo{height:clamp(260px,45dvh,420px);min-height:0}.profile-body{padding:19px}.person-title{padding-bottom:18px}.person-title h2{font-size:29px}.food-profile{padding:15px 0;margin:0}.food-description{font-size:16px}.pay{padding-top:14px;margin:0}.swipe-actions .btn{min-height:50px}.footer-note{display:none}.setup{padding:25px 20px 118px}.setup h1{font-size:31px}.setup-footer{padding:12px 20px calc(12px + env(safe-area-inset-bottom))}.match-layout.open .chat{height:calc(100dvh - 175px - env(safe-area-inset-bottom));min-height:260px}.chat-head{gap:8px}.chat-head .chat-name{min-width:0}.chat-form{padding:10px}.chat-form .input{font-size:16px}.toast{bottom:calc(145px + env(safe-area-inset-bottom))}}
@media(prefers-reduced-motion:reduce){.photo-track,.profile-card{transition:none!important}}


.logo{letter-spacing:-.055em;color:#d92539}.settings{max-width:620px;margin:auto}.settings-group{margin:26px 0}.settings-group h2{font-size:13px;letter-spacing:0;color:var(--muted);font-weight:600;margin-bottom:8px}.setting-row{display:flex;justify-content:space-between;align-items:center;gap:12px;text-align:left;background:#fff;width:100%;padding:17px 2px;min-height:54px;border-bottom:0;color:var(--ink);font-size:15px}.setting-row + .setting-row{border-top:1px solid var(--line)}.dialog .setting-row + .btn.full{margin-top:var(--space-4)}.setting-row:hover{color:var(--red)}.setting-row.danger{color:var(--red)}.setting-row span:last-child{color:var(--muted)}.safety-link{font-size:13px;font-weight:600;background:transparent;color:var(--muted);padding:10px 4px}.legal-links{display:flex;justify-content:center;flex-wrap:wrap;gap:12px;margin-top:16px}.consent{display:flex;align-items:flex-start;gap:9px;font-size:13px;line-height:1.5;margin:15px 0}.consent input{width:18px;height:18px;flex:none;accent-color:var(--red)}.dialog{max-height:85dvh;overflow:auto;text-align:left}.dialog .btn{margin-top:8px}.dialog h2{margin-bottom:12px}.dialog p{margin:8px 0}.dialog select,.dialog textarea{width:100%;padding:12px;border:1px solid var(--line);border-radius:8px;background:#fff;color:var(--ink)}.dialog textarea{min-height:90px;resize:vertical}.chat-head .safety-link{white-space:nowrap}.settings .muted{line-height:1.5}

.meetup-toolbar{padding:10px 16px;border-top:0;display:flex;align-items:center;justify-content:space-between;gap:10px;background:var(--paper)}.meetup-toolbar button{display:inline-flex;align-items:center;gap:8px;color:var(--red);background:transparent;font-weight:700;font-size:13px;padding:7px 0}.meetup-toolbar svg,.meetup-card svg{width:19px;height:19px;fill:none;stroke:currentColor;stroke-width:1.7;stroke-linecap:round;stroke-linejoin:round}.meetup-card{border:1px solid var(--line);border-radius:12px;background:var(--paper);align-self:flex-start;width:min(100%,380px);overflow:hidden;color:var(--ink);flex-shrink:0}.meetup-card.mine{align-self:flex-end}.meetup-card-head{display:flex;justify-content:space-between;align-items:center;gap:10px;padding:13px 15px;border-bottom:1px solid var(--line);font-size:13px;font-weight:700}.meetup-card-head span:first-child{display:flex;align-items:center;gap:7px}.meetup-state{font-size:11px;font-weight:700;color:var(--muted);background:#f2f2f2;border-radius:5px;padding:5px 7px;text-align:center}.meetup-state.pending{color:#80500e;background:#fff2d9}.meetup-state.accepted{color:#236243;background:#e9f5ed}.meetup-details{padding:15px;display:grid;gap:13px}.meetup-details div{display:grid;gap:4px;overflow-wrap:anywhere}.meetup-details small{font-size:11px;color:var(--muted)}.meetup-details strong{font-size:15px;line-height:1.3;white-space:pre-wrap}.meetup-details p{font-size:12px;color:var(--muted);line-height:1.4}.meetup-actions{padding:0 15px 14px;display:flex;flex-wrap:wrap;gap:8px}.meetup-actions button{flex:1;min-height:40px;padding:9px;font-size:12px}.meetup-card time{display:block;padding:0 15px 12px;font-size:10px;color:var(--muted);text-align:right}.meetup-form-note{font-size:12px;color:var(--muted);margin-bottom:15px}.meetup-toolbar .small{font-size:11px}.meetup-form input{min-width:0}.meetup-form .grid2{grid-template-columns:minmax(0,1fr) minmax(0,1fr)}
/* Compact inline consent: legal links must not inherit toolbar button spacing. */
.consent{display:flex;align-items:flex-start;gap:10px;margin:16px 0;font-size:13px;line-height:1.5;font-weight:400;text-align:left}
.consent input[type="checkbox"]{appearance:auto;-webkit-appearance:auto;flex:0 0 18px;width:18px;height:18px;min-height:0;margin:1px 0 0;padding:0;accent-color:var(--red);cursor:pointer}
.consent>span{flex:1;min-width:0;line-height:inherit}
.consent label{font:inherit;cursor:pointer}
.consent .safety-link{display:inline;padding:0;margin:0;border:0;border-radius:0;background:none;min-height:0;min-width:0;font:inherit;font-weight:600;line-height:inherit;color:var(--ink);text-decoration:underline;text-underline-offset:2px;vertical-align:baseline}
.consent .safety-link:hover{color:var(--red)}

/* UI refresh: consistent component sizes and an independent photo navigator. */
:root{--red:#d9203b;--ink:#19191b;--muted:#66666e;--line:#e5e5e9;--bg:#fff;--paper:#fff;--redlight:#fff0f2;--r:12px}
body{font-family:Helvetica,Arial,sans-serif;font-size:15px;line-height:1.45}h1,h2,h3{letter-spacing:-.035em}.logo{letter-spacing:-.05em;font-weight:800}.icon{display:inline-flex;align-items:center;justify-content:center;flex:none}.btn{min-height:46px;padding:11px 17px;border-radius:9px;font-size:14px;line-height:1.35}.btn.ghost{padding:8px 10px}.btn.secondary{border-color:#dedee3}.field{gap:7px;margin-bottom:16px}.field input,.field select,.field textarea,.input{min-height:46px;padding:11px 13px;border-radius:9px;border-color:#dedee3}.field label,.field-label{font-size:13px;color:var(--ink)}.field .food-textarea{min-height:116px}.choice button{border-radius:9px;padding:11px 15px}.choice button.selected{box-shadow:inset 0 0 0 1px var(--red)}
.top{height:66px;padding-inline:max(24px,calc((100vw - 960px)/2));gap:24px}.top .logo{font-size:28px}.nav{gap:28px}.nav button{font-size:13px;gap:7px;min-height:0}.nav svg{width:19px;height:19px}
.app{max-width:1008px;padding:30px 24px 64px}.app-heading,.discover-layout,.match-layout{max-width:960px}.app-heading{margin-bottom:20px}.app-heading h1{font-size:26px;line-height:1.2}.discover-layout{max-width:960px}.profile-card{display:grid;grid-template-columns:minmax(0, .93fr) minmax(0, 1fr);gap:38px;border:0;border-radius:0;overflow:visible;align-items:start;box-shadow:none;background:transparent}.profile-visual{min-width:0;touch-action:pan-y;position:relative}.profile-photo{height:auto;min-height:0;aspect-ratio:4/4.65;border-radius:14px;background:#f1f0ef;overflow:hidden;isolation:isolate}.profile-photo img{object-position:center 42%}.photo-track{position:absolute}.photo-slide{background:#f1f0ef}.avatar-fallback{display:flex;align-items:center;justify-content:center;flex-direction:column;gap:9px;font-weight:500;color:#747078;font-size:13px;inset:0;position:absolute}.avatar-fallback svg{height:34px;width:34px;stroke:currentColor;fill:none;stroke-width:1.4}.gallery-nav{display:flex;align-items:center;justify-content:space-between;gap:10px;margin-top:8px;min-height:42px}@media(hover:hover) and (pointer:fine){}.gallery-nav .photo-dots{position:static;display:flex;justify-content:center;gap:3px;flex:1;padding:0;background:none;z-index:auto}.gallery-nav .photo-dots button,.gallery-nav .photo-dots button.on{width:28px;height:38px;flex:0 0 28px;min-height:0;padding:0;border:0;background:transparent;box-shadow:none;border-radius:0;position:relative}.gallery-nav .photo-dots button:after{left:4px;right:4px;top:17px;height:4px;background:#d7d7dc;border-radius:4px}.gallery-nav .photo-dots button.on:after{background:var(--red)}.sr-only{position:absolute;width:1px;height:1px;padding:0;margin:-1px;overflow:hidden;clip:rect(0,0,0,0);white-space:nowrap;border:0}
.profile-body{padding:5px 0 0;display:block;min-width:0;min-height:0}.person-title{padding:0 0 24px;gap:12px;flex-wrap:nowrap;align-items:flex-start}.person-title h2{font-size:38px;line-height:1.12;font-weight:700;overflow-wrap:anywhere}.location{font-size:13px;margin-top:8px;display:flex;align-items:center;gap:5px;flex-wrap:wrap;line-height:1.4}.location svg{width:15px;height:15px}.profile-options{flex:none;width:42px;height:42px;padding:0;background:#f5f5f6;border:1px solid #eeeef0;border-radius:50%;display:grid;place-items:center;color:var(--ink)}@media(hover:hover) and (pointer:fine){.profile-options:hover{background:transparent}}.profile-options svg{width:21px;height:21px;fill:currentColor}.food-profile{border-top:1px solid var(--line);padding:21px 0;margin:0}.food-profile h3{font-size:13px;font-weight:600;color:var(--muted);margin-bottom:8px;letter-spacing:0}.food-description{font-size:17px;line-height:1.5;letter-spacing:-.012em}.pay{margin:0;padding:17px 0;border-top:1px solid var(--line);font-size:13px;align-items:flex-start}.pay strong{font-weight:600}.pay+.pay{margin:0}.swipe-actions .btn{min-height:48px;border-radius:10px;font-size:14px;line-height:1.2;padding:10px 14px}.swipe-actions svg{width:19px;height:19px}.swipe-actions .secondary{color:var(--ink)}.my-profile{max-width:1008px}.profile-page-actions{margin-top:20px;max-width:100%;grid-template-columns:1fr 1fr}.empty{padding:48px 22px;border:1px solid var(--line);border-radius:14px}.empty .big{font-size:32px;color:var(--red)}.empty h2{font-size:23px}.auth-box{max-width:360px}.auth-brand .logo{font-size:48px}.auth-brand{margin-bottom:30px}.auth-brand p{font-size:15px}.tabs{margin:12px 0 21px}.tabs button{font-size:14px;min-height:42px}.auth-note{font-size:12px;line-height:1.45}.legal-links{gap:14px;margin-top:10px}.legal-links .safety-link{font-size:12px;padding:8px 0}.setup{max-width:600px;padding-top:28px}.setup h1{font-size:30px}.setup .intro{margin-bottom:22px}.setup-footer-inner{max-width:552px}.setup-footer{padding-top:10px;padding-bottom:calc(10px + env(safe-area-inset-bottom))}.progress{margin-bottom:26px}.photo-slot{border-radius:10px}.settings{max-width:640px}.settings-group h2{font-size:12px;margin-bottom:5px}.setting-row{min-height:49px;padding:13px 0;font-size:14px}.match-layout{grid-template-columns:280px minmax(0,1fr);height:min(72vh,730px);min-height:480px;border-radius:14px}.match-list-title{padding:15px 16px;font-size:12px}.match-row{padding:12px 14px;gap:10px}.avatar{position:relative;width:44px;height:44px;background:#f0eff1;color:#66636a;display:grid;place-items:center}.avatar img{position:absolute;inset:0;width:100%;height:100%}.chat-head{padding:12px 16px}.chat-head .safety-link{min-height:42px;padding:8px;font-size:12px}.chat-body{padding:18px;gap:9px}.bubble{font-size:14px;padding:10px 13px}.chat-form{padding:10px 12px}.chat-form .btn{min-width:46px;padding:0}.meetup-toolbar{padding:6px 13px}.meetup-toolbar button{min-height:38px;font-size:13px}.meetup-toolbar .small{display:none}.meetup-card{border-radius:12px}.meetup-card-head{padding:12px 14px}.dialog{border-radius:16px;padding:24px;box-shadow:0 16px 60px #0002}.dialog h2{font-size:24px;line-height:1.2}.dialog p{font-size:14px}.dialog .btn{min-height:44px}.consent .safety-link{min-height:0;padding:0}
@media(min-width:761px){.my-profile .profile-page-actions{max-width:calc((100% - 38px) / 1.93);margin-left:auto;margin-top:-42px;position:relative;z-index:1}.discover-page.has-candidate .profile-body,.my-profile .profile-body{padding-bottom:62px}.discover-page.has-candidate .swipe-actions .btn,.my-profile .profile-page-actions .btn{min-height:46px}.discover-page.has-candidate .profile-card,.my-profile .profile-card{min-height:0}}
@media(max-width:760px){.top{height:58px;padding-inline:18px;gap:10px}.top .logo{font-size:27px}.nav{height:calc(60px + env(safe-area-inset-bottom));padding:0 12px env(safe-area-inset-bottom);gap:0}.nav button{min-height:0;gap:4px;font-size:11px;padding:7px 3px}.nav svg{width:22px;height:22px}.app{padding:18px 16px calc(84px + env(safe-area-inset-bottom));max-width:520px}.app-heading{margin-bottom:14px}.app-heading h1{font-size:23px}.profile-card{display:block;overflow:visible}.profile-photo{width:100%;aspect-ratio:1;height:auto;max-height:none;min-height:0;border-radius:12px}.gallery-nav{margin-top:5px;min-height:38px}.profile-body{padding:14px 1px 0}.person-title{padding-bottom:16px}.person-title h2{font-size:30px}.location{margin-top:6px;font-size:12px}.food-profile{padding:16px 0}.food-description{font-size:16px}.food-profile h3{font-size:12px;margin-bottom:6px}.pay{padding:14px 0;font-size:12px}.profile-options{width:40px;height:40px}.swipe-actions .btn{min-height:46px}.my-profile .profile-page-actions{margin-top:12px}.auth-main{padding:30px 24px}.auth-brand .logo{font-size:45px}.setup{padding:24px 18px 108px}.setup h1{font-size:28px}.setup-footer{padding-inline:18px}.match-layout{display:block;min-height:0;height:auto;max-width:100%}.match-layout.open .chat{height:calc(100dvh - 155px - env(safe-area-inset-bottom));min-height:240px}.match-layout.open{border-radius:12px}.chat-head{padding:9px 11px}.chat-body{padding:12px}.chat-form{padding:9px}.dialog-bg{padding:15px}.dialog{padding:20px}.meetup-form .grid2{gap:8px}}
@media(max-width:350px){.person-title h2{font-size:27px}.nav button{font-size:10px}.meetup-form .grid2{grid-template-columns:1fr}.profile-body .pay{gap:8px}.auth-main{padding-inline:19px}}

@media(min-width:761px){.my-profile .profile-page-actions{max-width:none;margin:20px 0 0;position:static}.discover-page.has-candidate .profile-body,.my-profile .profile-body{padding-bottom:0}.profile-body{align-self:center}}.gallery-nav .photo-count.sr-only{padding:0;bottom:auto;right:auto;background:none;color:inherit}.swipe-actions .btn{width:100%}.profile-visual:focus-visible{outline:2px solid var(--red);outline-offset:4px;border-radius:14px}
@media(min-width:761px){.profile-photo{aspect-ratio:4/4.25;max-height:470px}.profile-body{padding-top:0}.person-title{padding-bottom:20px}.food-profile{padding:19px 0}}@media(max-width:760px){.profile-body{padding-top:10px}.person-title{padding-bottom:13px}.food-profile{padding:12px 0}.pay{padding:12px 0}.gallery-nav{margin-top:4px}.discover-page .app-heading{margin-bottom:12px}}

.single-setup{max-width:560px;padding:32px 24px 48px}.single-setup .setup-header{align-items:center;gap:12px;margin-bottom:26px}.single-setup .setup-header h1{margin:0;line-height:1.15;font-size:30px}.single-setup .setup-header .btn{flex:none}.setup-section{margin:0 0 26px;padding:0 0 26px;border-bottom:1px solid var(--line)}.setup-section h2{font-size:19px;line-height:1.3;letter-spacing:-.02em;font-weight:700;margin:0 0 18px}.setup-section .choice:last-child,.setup-section .field:last-child{margin-bottom:0}.setup-section .photos{margin-bottom:18px}.single-setup .setup-submit{margin-top:4px}.single-setup .notice:empty{display:none}@media(max-width:760px){.single-setup{padding:24px 18px calc(32px + env(safe-area-inset-bottom))}.single-setup .setup-header h1{font-size:26px}.single-setup .setup-header{margin-bottom:24px}.setup-section{margin-bottom:22px;padding-bottom:22px}}
/* Consistent 4px spacing system across the entire application. */
:root{--space-1:4px;--space-2:8px;--space-3:12px;--space-4:16px;--space-5:20px;--space-6:24px;--space-8:32px;--space-10:40px;--gutter:24px;--header-height:72px;--nav-height:68px;--action-height:48px;--decision-height:58px;--bar-inset:var(--space-2);--content-width:960px}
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
.legal-links .safety-link{padding:8px 0;line-height:1.4}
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
 :root{--gutter:16px;--header-height:60px}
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
.launch-icon{position:fixed;inset:0;height:auto;display:flex;align-items:center;justify-content:center;background:#fff}
.launch-icon img{display:block;flex:none;margin:0;object-fit:contain;object-position:center}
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
.photo-primary{position:absolute;bottom:6px;left:50%;transform:translateX(-50%);border:none;border-radius:20px;background:#231f1bc9;color:white;padding:7px 9px;font-size:12px;font-weight:600;white-space:nowrap}
button.photo-primary{background:#fff;color:var(--ink);box-shadow:0 1px 8px #0002}
.status-panel{max-width:560px;margin:0 auto;background:var(--paper);padding:clamp(22px,5vw,42px);text-align:center;border:1px solid var(--line);border-radius:20px}
.status-panel .avatar{width:84px;height:84px;margin:0 auto 20px;font-size:30px}
.status-panel h2{font-size:24px;letter-spacing:-.5px;margin-bottom:12px}
.status-panel p{max-width:37ch;color:var(--muted);line-height:1.55;margin:0 auto 24px}
.status-panel .btn{display:flex;width:100%;justify-content:center;margin-top:10px}
.starter strong{display:block;color:var(--ink);font-size:17px;margin-bottom:6px}
.starter button{display:block;margin:10px auto 0;border:1px solid var(--line);background:var(--paper);border-radius:16px;color:var(--red);font:inherit;font-weight:600;padding:12px 16px;text-align:left;max-width:100%;line-height:1.4}
button:focus-visible{outline:3px solid var(--red);outline-offset:3px}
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
.presence.online{color:#26734b}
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
.filter-group input:checked+span{color:#bd1230;background:#fff1f4;border-color:var(--red);font-weight:600}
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
 .app.discover-page.has-candidate{--bar-width:488px}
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
.plus-top{position:sticky;top:0;z-index:1;background:white;display:flex;align-items:center;justify-content:space-between;padding:14px 16px 8px 24px}
.plus-top strong{font-size:21px;letter-spacing:-.7px;color:var(--red)}
.dialog .close-icon{background:transparent;border:0;box-shadow:none}
.plus-content{padding:0 24px 24px}
.plus-content .pass-card{background:transparent;padding:0;border:none;margin:0}
.plus-content .pass-card h2{font-size:clamp(30px,5vw,44px);letter-spacing:-.035em;margin:14px 0}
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
.discover-page .profile-visual .profile-photo,.setup .photos .photo-slot{width:100%;height:auto;min-height:0;max-height:none;aspect-ratio:4/5}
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
.profile-card .profile-caption .location{display:flex;align-items:flex-start;flex-wrap:nowrap;gap:6px;margin-top:4px;font-size:var(--profile-text);font-weight:400;line-height:1.5;letter-spacing:normal;color:var(--muted);overflow-wrap:anywhere}
.profile-card .profile-caption .location .icon svg{width:20px;height:20px;margin-top:2px;flex:none}
.portrait-tools:empty{display:none}
.portrait-tools .profile-options{position:static;color:var(--ink)}
.portrait-tools{margin-inline-start:auto;flex:none}
/* The last dot ends at 20.9 in a 24-unit viewBox. Align its ink, not the touch target. */
body .app .portrait-tools .profile-options{justify-items:end}
.portrait-tools .profile-options svg{fill:currentColor;transform:translateX(3px)}
.photo-bars{display:flex;justify-content:center;gap:6px;padding:12px 0}
.photo-bar{width:24px;height:4px;border-radius:4px;background:#d7d7dc}
.photo-bar.active{background:var(--red)}
.discover-page .photo-bars + .profile-body.taste-list{margin-top:0}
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
.profile-card .taste-list .taste-row :is(h3,p){margin:0;min-width:0;overflow-wrap:anywhere;font-size:var(--profile-text);line-height:1.5;letter-spacing:normal;text-align:left}
.taste-row h3{font-weight:400;color:var(--muted)}
.taste-row p{color:var(--ink);font-weight:600;white-space:pre-line}
.discover-page .swipe-actions .btn{border-radius:15px;min-height:50px;font-size:16px}
.discover-page .swipe-actions .btn:not(.secondary){box-shadow:0 4px 12px #d9203b22}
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
.pass-card h2{letter-spacing:-.035em;text-wrap:balance}
.pass-card .plus-pitch{font-size:16px;line-height:1.45;max-width:39ch;margin:0 0 20px}
.plus-content .pass-card h2{font-size:clamp(24px,5vw,30px);line-height:1.13;margin:6px 0 16px}
.pass-card .plus-benefits{margin:16px 0 20px;padding:0;border-block:1px solid var(--line)}
.pass-card .plus-benefits li{padding:12px 0}
.pass-card .plus-benefits span{margin-top:2px;line-height:1.4}
.pass-card .plan-summary{font-size:15px;margin-top:0}
.pass-card .plan-options button{margin-top:0}
.pass-card .preview-amount{white-space:nowrap;font-variant-numeric:tabular-nums}
.pass-card .btn[data-action=preview-purchase]{padding-inline:8px;letter-spacing:-.01em}
@media(max-height:740px){.plus-content{padding-bottom:18px}.plus-content .plus-benefits li{padding:9px 0}.plus-content .plus-pitch{margin-bottom:12px}}
.meetup-toolbar.preview-warning{display:block;text-align:center;font-size:12px;color:var(--muted);padding:9px}

.header-actions .location-filter{position:relative;min-height:36px;padding:6px 12px;font-size:13px}

.conversation-list .match-row{padding:16px 0;gap:14px;border-radius:0}
.conversation-list .meta{min-width:0;flex:1}
.conversation-list .avatar{display:grid;width:56px;height:56px;margin:0}
.snippet,.thread-name>*{display:block;white-space:nowrap;text-overflow:ellipsis;overflow:hidden}
.snippet{margin-top:5px;font-size:14px;color:var(--muted)}
.conversation{position:fixed;inset:0;height:100dvh;background:white;display:grid;grid-template-rows:auto auto minmax(0,1fr) auto;grid-template-columns:minmax(0,1fr);--edge:max(16px,calc((100% - 520px)/2))}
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
.thread-planner button{display:flex;align-items:center;gap:7px;font-weight:600;font-size:14px;color:var(--red);background:#fff1f3;padding:10px 15px;border-radius:22px;white-space:nowrap}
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
body .top .header-actions :is(.story-launch,.settings-wheel) .icon svg{width:24px;height:24px;stroke-width:1.85;stroke-linecap:round;stroke-linejoin:round;fill:none}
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
.chat-link strong,.like-row strong{font-size:17px;letter-spacing:-.25px}
.chat-link .meta{display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.chat-link .snippet{display:block}
.dialog-bg .dialog:has(.match-profile){scroll-padding-top:70px}
.app.match-profile{max-width:none;padding:0}
.match-profile>:is(.profile-card,.preview-controls){width:calc(100% - 32px);max-width:520px;margin-inline:auto}
.match-profile-top{margin:0;padding:calc(10px + env(safe-area-inset-top)) calc(max(16px,(100vw - 760px)/2) - 10px) 10px;border-bottom:1px solid var(--line);margin-bottom:14px}
.conversation .chat-body{overflow-anchor:none;scroll-behavior:auto;overscroll-behavior-y:none;touch-action:pan-y}
body:has(.conversation){overflow:hidden;overscroll-behavior:none}
.plan-info strong{font-size:17px;letter-spacing:-.35px}
.plan-info small{color:var(--muted);font-size:13px}
.conversation-list .match-row{gap:0}
.conversation-list .avatar-link{padding-right:14px}
/* Shared page rhythm, controls and responsive gutters */
:root{--page-gap:clamp(20px,3vw,28px);--control-radius:13px;--line:#e7e7ec;--muted:#686873}
.app:is(.inbox,.settings,.discover-page):not(.match-profile){padding-top:var(--page-gap)}
.app .app-heading,.app .profile-card .identity-line{
 display:flex;align-items:center;min-height:var(--action-height);padding-block:0
}
.app .profile-card .profile-details{align-items:flex-start}
.app .profile-card .profile-caption .location{margin-top:0}

.app .app-heading h1,.single-setup .setup-header h1,.profile-card .identity-line h2{font-weight:700;font-size:clamp(25px,4vw,30px);line-height:1.16;letter-spacing:-.95px}
.app .app-heading .btn{min-height:var(--action-height);padding:0 12px}
.app .profile-details .profile-caption{padding:0}
.discover-page .profile-visual{border-radius:20px}
.discover-page .swipe-actions .btn,.dialog .btn,.auth-box .btn,.status-panel .btn,.setup-footer .btn{border-radius:var(--control-radius);font-weight:600}
.auth-box .field,.single-setup .field,.meetup-form .field{margin-bottom:18px;gap:8px}
.auth-box .field label,.single-setup .field label,.meetup-form .field label{font-size:14px;font-weight:600}
.auth-box .field input,.single-setup .field :is(input,textarea,select),.meetup-form .field input,.input{border-radius:var(--control-radius)}
.auth-box,.single-setup{line-height:1.45}
.single-setup .setup-section{padding-bottom:24px;margin-bottom:24px}
.single-setup .setup-section h2,.settings-group h2{letter-spacing:-.25px}
.settings .settings-group{margin-bottom:28px}
.settings .settings-group h2{font-size:14px;font-weight:600;line-height:1.4;color:var(--muted);margin:0 0 6px;text-transform:none}
.settings-group .setting-row{min-height:54px;padding:14px 0;font-size:16px}
.settings .plan-info>div{border:0;padding:14px 16px;background:#f6f6f8;border-radius:14px}
.settings .plan-info small{font-size:13px}
.dialog-bg .dialog:not(:has(.match-profile,.plus-top)){border-radius:22px;padding:clamp(18px,4vw,26px)}
.dialog h2,.status-panel h2{line-height:1.2;letter-spacing:-.6px}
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
 .plus-content{padding:0 18px 20px}.plus-top{padding:12px 12px 8px 18px}
 .app .app-heading{margin-bottom:16px}.profile-details{margin-bottom:14px}


 .conversation-list .chat-link,.conversation-list .avatar-link,.like-list .like-row{padding-block:14px}
}
/* Shared controls and content spacing */
:root{--ui-icon:24px;--ui-hit:var(--action-height);--action-font:15px;--control-radius:12px;--panel-radius:18px;--panel-inset:20px;--panel-gap:16px;--page-gap:24px}
@media(max-width:760px){.app:is(.discover-page,.inbox){--page-gap:var(--gutter)}}
/* Align the visible capitals with the photo edge, independent of badge and back button height. */
.app:is(.discover-page,.inbox) > .app-heading{
 --title-size:clamp(25px,4vw,30px);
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
body .password-wrap button,body .photo-slot button:is(.photo-primary,.replace-photo){
 box-sizing:border-box;min-height:var(--action-height);height:var(--action-height);padding:0 12px;
 border-radius:var(--control-radius);font-size:var(--action-font);font-weight:600;letter-spacing:normal;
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
 background:#f7f7f9;color:var(--ink);border:1px solid transparent;text-align:left
}
body .pass-card .plan-options button[aria-pressed=true]{background:var(--redlight);border-color:var(--red);color:var(--red)}
.pass-card .plan-options button::before{content:"";flex:none;box-sizing:border-box;width:16px;height:16px;border-radius:50%;background:white;border:1.5px solid #b7b7c1}
.pass-card .plan-options button[aria-pressed=true]::before{border:5px solid var(--red)}
.pass-card .plan-options strong{margin-left:auto;font-size:inherit;white-space:nowrap;font-weight:700;font-variant-numeric:tabular-nums}
.pass-card .plan-options small{font-size:12px;font-weight:500}
@media(max-width:360px){body .pass-card .plan-options button{gap:7px;padding-inline:9px}}
body .app .swipe-actions,body .own-preview .preview-controls{display:grid;grid-template-columns:repeat(2,minmax(0,1fr))}
body .own-preview .preview-controls button:only-child{grid-column:1/-1}
body .conversation .starter button{width:100%;height:auto;padding-block:4px}
body .setup .photos{align-items:start}
body .setup .photos .photo-slot:has(img){aspect-ratio:auto;background:transparent;overflow:visible;border:0;cursor:default}
body .setup .photos .photo-slot img{display:block;aspect-ratio:4/5;height:auto;border-radius:var(--control-radius)}
body .photo-slot :is(.photo-primary,.replace-photo){
 position:static;transform:none;display:grid;place-items:center;width:100%;height:var(--action-height);
 padding:0 2px;background:white;border:1px solid var(--line);border-radius:var(--control-radius);color:var(--ink);box-shadow:none
}
body .photo-slot span.photo-primary{background:var(--redlight);border-color:transparent;color:var(--red);font-size:var(--action-font);font-weight:600}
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
body .header-actions :is(.settings-wheel,.location-filter,.story-launch),body .portrait-tools .profile-options,body .thread-menu,body .thread-back,body .dialog .close-icon{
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
body .status-panel h2{margin:0;font-size:21px;font-weight:700;line-height:1.25;letter-spacing:-.55px;color:var(--ink)}
body .status-panel p{margin:0 auto;max-width:38ch;line-height:1.5;font-size:15px;color:var(--muted);text-wrap:pretty}
body .status-panel .btn{width:100%;margin:var(--space-2) 0 0}
body .status-panel .btn+.btn{margin-top:0}
body .settings .plan-info .plan-details{display:grid;gap:var(--space-2);padding:var(--panel-inset);border-radius:var(--panel-radius);background:#f6f6f8}
.plan-details .btn{margin-top:var(--space-2)}
@media(max-width:380px){
 body #location-form .filters-footer .btn,body .app .swipe-actions button.btn:not(.ghost,.close-icon),body .meetup-card button.btn:not(.ghost,.close-icon){padding-inline:6px}
}
.profile-visual .photo-track{transform:translate3d(calc(var(--position) + var(--drag,0px)),0,0);transition:transform .22s cubic-bezier(.2,.7,.2,1)}
.profile-visual .photo-track.dragging{transition:none}
.profile-visual .photo-slide{backface-visibility:hidden;transition:none}
.photo-slide:has(img) .avatar-fallback{visibility:hidden}
.profile-visual .photo-track{will-change:transform}
.profile-visual .profile-photo{overscroll-behavior-x:none;overscroll-behavior-y:auto}
.profile-visual .profile-photo{touch-action:pan-y;overflow:hidden;user-select:none;-webkit-user-select:none}
@media(prefers-reduced-motion:reduce){.profile-visual .photo-track{transition:none}}
/* Keep the navigation and fixed actions aligned with the active tab. */
.nav-content{display:contents}
.top:has(.nav){grid-template-columns:minmax(0,1fr) auto}
.top .nav{
 position:fixed;inset:auto 0 0;z-index:20;display:grid;grid-template-columns:repeat(4,minmax(0,1fr));
 width:100%;height:calc(var(--nav-height) + env(safe-area-inset-bottom));box-sizing:border-box;
 gap:0;padding:0 max(8px,calc((100% - 520px)/2)) env(safe-area-inset-bottom);
 background:white;border-top:1px solid var(--line)
}
.top .nav button[aria-current]{
 width:100%;min-width:0;height:100%;display:flex;flex-direction:column;align-items:center;justify-content:center;
 gap:4px;padding:5px 2px 1px;border:0;border-top:2px solid transparent;font-size:12px;line-height:1.2;font-weight:600
}
.top .nav button[aria-current=page]{border-top-color:var(--red)}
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
  --portrait-width:clamp(160px,calc((100dvh - var(--portrait-space)) * .8),520px);
  --content-width:max(300px,var(--portrait-width));
  --desktop-inset:calc((100% - var(--content-width)) / 2)
 }
 .app.discover-page.has-candidate{--bar-width:var(--content-width)}
 .app.discover-page .profile-visual,.app.discover-page .loading-profile{max-width:var(--portrait-width);margin-inline:auto}
 .app.discover-page:has(>.likes-heading) .profile-visual{max-width:clamp(160px,calc((100dvh - var(--portrait-space) - 22px - var(--panel-gap)) * .8),var(--content-width))}
}
.profile-visual .profile-caption{position:absolute;inset:auto 0 0;z-index:2;pointer-events:none;padding:64px 20px 18px;background:linear-gradient(transparent,rgba(0,0,0,.72))}
.profile-card .profile-visual .identity-line{min-height:0}
.profile-card .profile-visual .identity-line h2{color:white;text-shadow:0 1px 4px #0005}
.profile-visual .portrait-tools{position:absolute;inset:0 0 auto auto;z-index:4;padding:6px 8px 44px 52px;pointer-events:none;background:radial-gradient(ellipse at top right,#0008,transparent 72%)}
body .app .profile-visual .portrait-tools .profile-options{color:white;justify-items:center;pointer-events:auto}
.profile-visual .portrait-tools .profile-options svg{transform:none;filter:drop-shadow(0 1px 2px #0008)}
.conversation-head.settings-head{position:sticky;top:0;background:white;z-index:15}
.settings-head h1{margin:0;font-size:18px;font-weight:700;letter-spacing:-.4px;line-height:1.3}
.settings-head + .app.settings{padding-bottom:calc(var(--space-6) + env(safe-area-inset-bottom))}
.setup.single-setup.profile-editor{max-width:calc(520px + 2 * var(--gutter));margin:auto;padding:24px var(--gutter) calc(24px + env(safe-area-inset-bottom))}
.profile-editor .setup-section h2{font-size:19px;line-height:1.3;margin:0 0 16px}
.single-setup .setup-section:last-of-type{border-bottom:0;padding-bottom:0}
.profile-editor .setup-section .photos{margin:0;grid-template-columns:repeat(3,minmax(0,1fr))}
.profile-editor .photos .photo-slot{position:relative;min-width:0}
body .profile-editor .photos .photo-slot button.replace-photo{position:absolute;inset:0 0 auto auto;width:44px;height:44px;border:0;background:transparent;color:white}
.profile-editor .replace-photo svg{box-sizing:content-box;padding:6px;background:#141418a8;border-radius:10px}
.profile-editor :is(input,textarea,select,.choice){scroll-margin-top:calc(84px + env(safe-area-inset-top))}
.profile-editor .setup-section .choice[aria-label="pay"]{grid-template-columns:1fr}

.dialog:has(.match-celebration){background:linear-gradient(180deg,#fff1f3,white 46%);padding:clamp(20px,5vw,28px)}
.match-celebration{text-align:center}
.match-pair{display:flex;justify-content:center;position:relative;margin:0 auto 26px}
.dialog .match-pair .avatar{position:relative;width:clamp(76px,22vw,100px);height:clamp(76px,22vw,100px);margin:0;border-radius:50%;border:4px solid white;box-shadow:0 4px 14px #50132118;overflow:hidden}
.match-pair .avatar + .avatar{margin-left:-10px}
.match-pair>img{position:absolute;bottom:-10px;left:50%;transform:translateX(-50%);background:white;border-radius:50%;padding:5px;box-shadow:0 3px 10px #50132120}
.dialog .match-celebration h2{margin:0 0 8px;font-size:clamp(25px,6vw,30px);letter-spacing:-.95px}
.dialog .match-celebration p{max-width:30ch;margin:0 auto 24px;text-wrap:balance;font-size:16px;line-height:1.45}
body .dialog .match-celebration .btn{margin:0}
body .dialog .match-celebration .btn+.btn{margin-top:12px}
.auth:has(>.auth-footer){display:flex;flex-direction:column;min-height:100vh;min-height:100dvh}
.auth>.auth-main{flex:1 0 auto}
.auth>.auth-footer{flex:none;width:100%;padding:12px var(--gutter) calc(20px + env(safe-area-inset-bottom))}
.auth-footer .legal-links{margin:0}

body .dialog-bg{background:rgba(26,19,24,.32);-webkit-backdrop-filter:blur(10px);backdrop-filter:blur(10px)}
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
.active-plan .plan-status{font-size:13px;letter-spacing:0;line-height:24px;padding:0 10px;border-radius:12px;color:var(--ink);background:#e7e7eb}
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
.inbox :is(.dates-list,.conversation-list) h2{font-size:17px;line-height:1.3;letter-spacing:-.35px;margin:0}
.inbox .date-link{background:#fff2f4;border:none;border-radius:18px;padding:14px;gap:14px;color:var(--ink)}
.inbox .date-link time{display:grid;place-content:center;border-radius:12px;background:white;width:52px;height:56px;font-size:11px;letter-spacing:.6px;text-transform:uppercase}
.inbox .date-link time strong{font-size:22px;line-height:1.1;letter-spacing:-.6px}
.inbox .date-link .details strong{font-size:17px}
.inbox .date-link small{font-size:14px;line-height:1.4}
.inbox .match-portrait{position:relative;display:block}
.inbox .match-portrait .avatar{width:60px;height:60px}
.inbox .chat-pin{position:absolute;right:-3px;bottom:-2px;background:var(--red);color:white;border:2px solid white;border-radius:50%;width:24px;height:24px;display:grid;place-items:center}
.inbox .chat-pin svg{width:13px;height:13px;stroke:currentColor;stroke-width:2;fill:none;stroke-linejoin:round;stroke-linecap:round;transform:rotate(35deg)}
.inbox .chat-link .meta strong{display:block;overflow:hidden;text-overflow:ellipsis;line-height:1.25}
.inbox .chat-link .snippet{font-size:15px;line-height:1.35;margin-top:3px}
.inbox .chat-link .meta .date-signal{margin:7px 0 0}
.inbox .chat-link .row-arrow{color:#94949e}

body .status-panel h2{letter-spacing:-.7px}
.conversation .bubble{border-radius:18px 18px 18px 5px}
.conversation .bubble.mine{border-radius:18px 18px 5px 18px}
.table-art{display:block;width:90px;height:52px;color:var(--red);margin:0 auto}
.top .nav button[data-value=matches]{position:relative}
.invitation-badge{position:absolute;top:7px;left:calc(50% + 7px);min-width:18px;height:18px;padding:0 4px;border-radius:12px;background:var(--red);border:1px solid white;color:white;font-size:11px;line-height:16px;font-weight:700}

@media(prefers-reduced-motion:no-preference){
 .top .brand-mark.pulse{animation:brand-pop .26s ease-in-out;transform-origin:center}
 .top .nav button[aria-current=page] svg,.match-pair>img{animation:food-pop .28s ease-out}
 @keyframes brand-pop{0%,100%{transform:scale(1)}48%{transform:scale(1.14)}}
 @keyframes food-pop{0%{scale:.9}65%{scale:1.08}100%{scale:1}}

}
@media(max-width:1024px),(pointer:coarse){
 html body #root :is(input,select,textarea,[contenteditable=true]),html body #overlay :is(input,select,textarea,[contenteditable=true]){font-size:16px!important}
}
.tab-pending{display:grid;gap:16px}
.tab-pending i{height:76px;border-radius:16px;background:linear-gradient(#f2f2f5,#f2f2f5) 82px 20px/35% 12px no-repeat,linear-gradient(#f5f5f7,#f5f5f7) 82px 44px/53% 11px no-repeat,radial-gradient(circle at 36px 38px,#f3f3f6 27px,transparent 28px)}
.story-stage{position:relative;display:grid;place-items:center;aspect-ratio:9/16;width:min(100%,max(175px,29dvh),285px);margin:0 auto 14px;border-radius:20px;overflow:hidden;background:#f6f6f8}
.story-stage canvas{display:block;width:100%;height:auto}
.story-stage [hidden],.story-buttons [hidden]{display:none!important}
.story-stage span{text-align:center;color:var(--muted);font-size:14px;padding:12px}
.story-photos,.story-styles,.story-buttons{display:flex;justify-content:center;gap:10px}
.story-photos button{width:54px;height:54px;min-height:0;padding:0;border:0;overflow:hidden;border-radius:12px;background:var(--line)}
.story-photos img{display:block;width:100%;height:100%;object-fit:cover}
.story-photos [aria-pressed=true]{outline:2px solid var(--red);outline-offset:2px}
.story-styles{margin-top:16px}
.story-styles button,.story-buttons .btn{flex:1;min-width:0;margin:0}
.story-styles button{min-height:48px;border:1px solid var(--line);border-radius:12px;color:var(--ink);background:white;font-size:15px;font-weight:600}
.story-styles button[aria-pressed=true]{background:var(--redlight);border-color:var(--red);color:var(--red)}
body .top .header-actions{position:relative;right:calc((var(--ui-hit) - 20px)/ -2)}
body .top .header-actions button .icon{display:flex;align-items:center;justify-content:center}
.story-editor .usage-control{font-size:15px;margin:0;padding:12px 0}
.story-editor .story-stage{border:1px solid var(--line);border-radius:16px;background:white;margin-bottom:18px}
.story-editor .story-styles{background:#f3f4f7;border-radius:14px;padding:4px;gap:4px;margin:18px 0 8px}
.story-editor .story-styles button{border:none;background:transparent;color:var(--muted);min-height:40px;border-radius:11px}
.story-editor .story-styles button[aria-pressed=true]{background:white;color:var(--ink);box-shadow:0 1px 4px #1112}
.story-editor>p.small{text-align:center;font-size:13px}
.story-editor .story-photos{flex-wrap:wrap}
.story-editor>p{margin:12px 0 18px;line-height:1.45}
.story-editor .story-buttons{margin-top:6px}
@media(min-width:761px){
 body .top,body .top:has(.nav),body .top .nav{padding-inline:var(--desktop-inset)}
 body .app:not(.match-profile),body .setup.single-setup,body .setup.single-setup.profile-editor{max-width:calc(var(--content-width) + 2 * var(--gutter));margin-inline:auto;padding-inline:var(--gutter)}
 body .auth-box,body .app.match-profile>.profile-card{width:var(--content-width);max-width:100%;margin-inline:auto}
 body .conversation,body .conversation-head,body .conversation-head.settings-head,body .app .match-profile-top{--edge:var(--desktop-inset)}
 body .dialog-bg .dialog:not(:has(.match-profile)){max-width:var(--content-width)}
}
body .settings .plan-info .plan-details{background:linear-gradient(120deg,#fff0f3,#fff8f4);border:1px solid #f9dce1;grid-template-rows:auto;align-content:center;min-height:142px;gap:8px}
body .settings .plan-info .plan-details strong{display:flex;align-items:center;font-size:20px;letter-spacing:-.6px;color:var(--ink)}
body .plan-info .logo{font-size:20px;letter-spacing:-.7px;color:var(--ink);gap:5px}
body .plan-info .logo .brand-mark{height:26px;width:26px}
.plan-info .plan-details:not(.active-plan) .logo{margin-right:5px}
body .plan-info .plan-details .plan-status{margin-left:auto;color:var(--red);background:white;font-size:12px}
body .plan-info .plan-details small{font-size:14px;color:var(--muted)}
body .plan-info .active-plan .logo{color:var(--red)}
body .settings .plan-info[aria-busy=true] .plan-details strong{color:transparent}
body .settings .plan-info .plan-details{min-height:calc(116px + 2 * var(--panel-inset))}
.auth-help{display:block;margin:10px auto 0;padding:12px;background:transparent;color:var(--red);font-size:15px;font-weight:600;border:0}
.auth-box .recovery-heading{font-size:24px;letter-spacing:-.7px;margin-bottom:20px}
/* Use the same header box and left alignment on tab and detail screens. */
body .top,body .conversation-head,body .app .match-profile-top{
 height:var(--header-height);min-height:var(--header-height);box-sizing:border-box;
 padding-block:0;align-items:center;border-bottom:1px solid var(--line)
}
body .conversation-head,body .app .match-profile-top{
 padding-left:max(0px,calc(var(--edge) - 18px));padding-right:max(0px,calc(var(--edge) - 10px))
}
body :is(.conversation-head,.match-profile-top) .thread-back svg{translate:min(0px,calc(var(--gutter) - 18px)) 0}
body .conversation-head.settings-head h1,body .app .match-profile-top>strong{
 display:flex;align-items:center;min-width:0;margin:0;line-height:1.2;font-size:18px;font-weight:700;letter-spacing:-.4px
}
@media(min-width:521px) and (max-width:760px){
 body .conversation,body .conversation-head,body .conversation-head.settings-head,body .app .match-profile-top{--edge:calc((100% - 488px)/2)}
}
body button.btn:disabled{opacity:1}
body .story-buttons button:disabled{cursor:progress}
body .conversation-head.settings-head h1{padding:0}
body .story-buttons .btn.full+.btn.full{margin-top:0}
body button{-webkit-tap-highlight-color:transparent}
/* Illustrated quiet screens and Snack Match */
.quiet-page{display:grid;gap:var(--panel-gap);width:100%;min-width:0}
body .top .nav button[aria-current] .nav-content svg{width:26px;height:26px;flex:none;stroke-width:1.9}
body .top .nav button:is([data-value=profile],[data-value=likes]) .nav-content svg{transform:scale(1.12);stroke-width:1.7}
body .app.discover-page.has-candidate .swipe-actions button.btn[data-action=swipe]{border-radius:16px;box-shadow:none;font-weight:700;letter-spacing:-.3px;border:0}
body .app.discover-page.has-candidate .swipe-actions button.btn.secondary{background:#eff1f4;color:#252b35}
body .app.discover-page.has-candidate .swipe-actions button.btn svg{stroke-width:2.3}
body .app.discover-page.has-candidate .swipe-actions button.btn[data-value=yes] svg{fill:currentColor;stroke-width:1.2}
body .app.discover-page.has-candidate .swipe-actions button.btn:active{filter:brightness(.94)}
@media(prefers-reduced-motion:no-preference){
 body .app.discover-page.has-candidate .swipe-actions button.btn:active{transform:scale(.975)}
}
.snack-combo{color:#445366;font-weight:700;min-height:20px;line-height:20px;font-size:14px}
body .app .plus-link{display:flex;align-items:center;justify-content:space-between;gap:12px;width:100%;padding:16px;border:1px solid var(--line);border-radius:18px;background:white;color:var(--ink);text-align:left}
.plus-link strong{display:block;font-size:19px;font-weight:700;letter-spacing:-.6px;line-height:1.2}
.plus-link strong span{color:var(--red);font-size:1.1em}
.plus-link small{display:block;font-size:14px;font-weight:400;line-height:1.4;color:var(--muted);margin-top:4px}
body .app .plus-link .row-arrow{color:var(--red)}
body .app .plus-link:active{background:#fff6f7}
.liked-grid{list-style:none;padding:0;margin:var(--panel-gap) 0 0;display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:clamp(10px,3vw,16px)}
.liked-grid .liked-person{position:relative;isolation:isolate;display:flex;align-items:flex-end;width:100%;aspect-ratio:4/5;border:0;border-radius:18px;padding:0;overflow:hidden;background:#465969;color:white;text-align:left;cursor:pointer}
.liked-initial,.liked-person img,.liked-person:after{position:absolute;inset:0;width:100%;height:100%;pointer-events:none}
.liked-initial{display:grid;place-items:center;font-size:40px;font-weight:700;color:#fff9}
.liked-person img{object-fit:cover;object-position:50% 32%}
.liked-person:after{content:"";background:linear-gradient(transparent 44%,#07091038 60%,#070910dc)}
.liked-caption{z-index:1;width:100%;min-width:0;padding:clamp(10px,3.4vw,16px)}
.liked-caption strong,.liked-caption small{display:block;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:white;line-height:1.25}
.liked-caption strong{font-size:clamp(17px,4.8vw,22px);letter-spacing:-.5px;font-weight:700}
.liked-caption small{font-size:14px;margin-top:3px}
.liked-person:focus-visible{outline:3px solid var(--red);outline-offset:3px}
@media(hover:hover) and (prefers-reduced-motion:no-preference){
 .liked-person img{transition:transform .2s ease-out}
 .liked-person:hover img{transform:scale(1.04)}
}
.quiet-hero,.pair-launch{border-radius:20px;padding:var(--panel-inset);text-align:center;min-width:0}
.quiet-hero{background:white;border:1px solid var(--line);position:relative;overflow:hidden}
.snack-tile:not(.open):before{content:"";position:absolute;inset:0;pointer-events:none;background:repeating-linear-gradient(90deg,#3448610c 0 12px,transparent 12px 24px),repeating-linear-gradient(#3448610c 0 12px,transparent 12px 24px)}
.quiet-art{position:relative;width:min(76%,220px);margin:0 auto 12px}
.quiet-art svg{display:block;width:100%}
.quiet-hero h2{font-size:clamp(22px,5vw,26px);line-height:1.16;letter-spacing:-.85px;margin:0;text-wrap:balance}
.quiet-hero p{font-size:15px;line-height:1.45;color:#535965;text-wrap:pretty;margin:10px auto 18px;max-width:34ch}
body .quiet-hero .btn.full+.btn.full{margin-top:10px}
.pair-launch{border:1px solid var(--line);background:white;text-align:left;color:var(--ink)}
.pair-launch{display:flex;align-items:center;gap:16px;width:100%;font:inherit}
.pair-launch strong{display:block;letter-spacing:-.5px;line-height:1.2;font-weight:700;font-size:19px;margin:4px 0 6px}
.pair-launch small{text-transform:uppercase;font-size:11px;letter-spacing:1.1px;color:var(--red);font-weight:700}
.pair-launch span span{display:block;font-size:14px;line-height:1.35;color:var(--muted)}
.pair-launch .row-arrow{margin-left:auto;flex:none;color:var(--muted)}
.tile-fan{position:relative;width:76px;height:76px;flex:none}
.tile-fan svg{width:50px;height:62px;padding:4px;background:#fff5d8;border-radius:10px;position:absolute;top:3px;left:0;rotate:-13deg;border:2px solid white}
.tile-fan svg+svg{left:24px;top:12px;rotate:12deg;background:#ffdde1}
.empty-likes .quiet-art{width:165px}
body .dialog-bg .dialog:has(.snack-game){padding:18px;width:min(100%,420px)}
.snack-head{display:flex;justify-content:space-between;align-items:center}
.snack-head h2{margin:0}
.snack-head button{margin-right:-10px}
body .dialog .snack-game p{font-size:15px;line-height:1.4;margin:4px 0 14px;color:var(--muted)}
.snack-score{color:var(--red);font-size:15px;font-weight:600;min-height:22px;font-variant-numeric:tabular-nums}
.snack-grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));width:min(100%,max(194px,39dvh));margin:12px auto 18px;gap:8px}
.snack-grid .snack-tile{padding:0;aspect-ratio:1;min-height:0;min-width:0;width:100%;position:relative;display:grid;place-items:center;border:1px solid #d5dee5;border-radius:13px;overflow:hidden;background:#e8eef2}
.snack-tile:not(.open):after{content:"?";color:var(--red);font-size:25px;font-weight:700}
.snack-grid .open{background:#fff6dc;border-color:#f2c882}
.snack-grid .paired{background:#f5f5f8;border-color:transparent;cursor:default}
.snack-tile svg{position:absolute;width:68%;max-height:85%}
.snack-tile.paired svg{width:56%}
@media(prefers-reduced-motion:no-preference){.snack-tile.open svg{animation:food-pop .2s ease-out}}
body .conversation .chat-body .starter{width:100%;margin:auto;padding:14px 0}
body .conversation .conversation-head .thread-back{margin-right:4px}
body .conversation .conversation-head .thread-menu svg{translate:5px 0}
body .conversation .thread-person .avatar{width:36px;height:36px;flex:none}
body .conversation .thread-name strong{font-size:18px;letter-spacing:-.45px;line-height:1.2}
body .conversation .starter strong{font-size:23px;letter-spacing:-.7px;margin:14px 0 6px}
.starter .intro-pair{display:flex;align-items:center;justify-content:center}
.starter .intro-pair .avatar{display:grid;margin:0;width:84px;height:84px;border:3px solid white}
.starter .intro-pair .avatar+.avatar{margin-left:-16px}
.starter .prompts{display:flex;flex-direction:column;align-items:center;gap:10px;margin-top:22px}
body .conversation .starter button{background:white;border:1px solid var(--line);width:fit-content;border-radius:24px;padding:11px 17px;font-weight:500;font-size:15px;line-height:1.35;color:var(--ink);margin:0}
body .conversation .starter button:focus-visible,body .conversation .starter button:active{border-color:var(--red);color:var(--red)}

@media(max-width:380px),(min-width:761px) and (max-height:720px){
 .tile-fan{width:56px;scale:.76;transform-origin:left center}
 .pair-launch{gap:10px;padding:14px}
}
body .discover-page .profile-card .taste-list{display:flex;flex-direction:column;gap:0;border:1px solid var(--line);border-radius:18px;padding:0 16px}
body .discover-page .profile-card .taste-list .taste-row:nth-child(n){display:grid;grid-template-columns:22px minmax(0,1fr);gap:3px 10px;border-radius:0;background:white;padding:13px 0}
body .discover-page .profile-card .taste-list .taste-row+.taste-row{border-top:1px solid var(--line)}
body .discover-page .profile-card .taste-list .taste-row:nth-child(n) p{grid-column:2;text-align:left;font-size:16px;overflow-wrap:anywhere}
@media(max-width:760px){body .top:has(.nav){padding-right:var(--gutter)}}
@media(min-width:521px) and (max-width:760px){body .top:has(.nav){padding-right:calc((100% - 488px)/2)}}
body .app.discover-page.has-candidate .swipe-actions{display:flex;align-items:center;justify-content:start;gap:10px}
body .app.discover-page.has-candidate .swipe-actions button.btn[data-action=swipe]{border-radius:40px;flex:none;width:min(38vw,152px);min-width:0}
body .app.discover-page.has-candidate .swipe-actions button.btn[data-value=no]{width:var(--decision-height);padding:0}
.games-button svg{width:23px;height:23px;fill:none;stroke:currentColor;stroke-width:1.8;stroke-linecap:round;stroke-linejoin:round}
body .thread-planner{flex-wrap:wrap}
body .thread-planner .date-summary:not([hidden]){order:3;width:100%;text-align:left}
@media(prefers-reduced-motion:no-preference){
 .launch-icon img{animation:brand-pop .26s ease-in-out}
 .decision-in{animation:arrive .2s ease-out}
 @keyframes arrive{from{transform:translateY(9px)}to{transform:translateY(0)}}
}
/* Shared rhythm and interaction feedback */
:root{--control-radius:15px;--panel-inset:20px;--soft:#f6f7fa;--ink:#191a20;--muted:#616571;--line:#e6e7ec}
body{font-kerning:normal;-webkit-font-smoothing:antialiased}
body :is(button,a,[tabindex]):focus-visible{outline:3px solid #de193b88;outline-offset:3px}
body .app .app-heading h1,body .setup-header h1{font-size:26px;letter-spacing:-1px;line-height:1.18}
body .app .likes-heading{gap:10px;align-items:center;margin-bottom:16px}
body .likes-heading .likes-count{background:#ffedf1;color:#c31637;font-size:14px;font-weight:700;min-width:29px;height:29px;display:inline-grid;place-items:center;padding:0 8px;border-radius:18px}
body .app .btn,body .dialog .btn,body .single-setup .btn,body .auth-box .btn{font-size:16px;letter-spacing:-.25px;font-weight:650}
body .top .nav button[aria-current]{border-top-color:transparent;position:relative;color:var(--muted);font-weight:600}
body .top .nav button[aria-current=page]{color:var(--red)}
body .top .nav button[aria-current=page]:after{content:"";position:absolute;top:-2px;left:50%;transform:translateX(-50%);width:min(58%,56px);height:3px;background:currentColor;border-radius:0 0 6px 6px}
body .top .nav button[data-waiting]{color:var(--red)}
body .top .nav button[data-waiting]:before{content:"";position:absolute;bottom:2px;height:2px;width:30px;border-radius:10px;background:currentColor}
body .header-actions .location-filter[data-active=true]:after{content:"";position:absolute;right:6px;top:6px;width:7px;height:7px;background:var(--red);border:2px solid white;border-radius:50%}
@media(hover:hover){
 body .app :is(.setting-row,.chat-link,.avatar-link,.plus-link):hover,body .top .nav button:hover{color:var(--red)}
 body button.btn:not(.secondary,.ghost):enabled:hover{filter:brightness(.95)}
 body button.btn.secondary:enabled:hover{border-color:#a6a8b3}
}
@media(prefers-reduced-motion:no-preference){
 body .btn:active:not(:disabled),body .dialog .pair-launch:active{transform:scale(.982)}
 body .dialog-bg>.dialog:not(:has(.match-profile,.snack-game)){animation:sheet-in .16s cubic-bezier(.2,.75,.3,1)}
 @keyframes sheet-in{from{transform:translateY(9px)}to{transform:none}}
}
body :is(.auth-box,.dialog,.single-setup,.app) :is(input:not([type=radio],[type=checkbox],[type=range]),textarea){font-size:16px}
body :is(.auth-box,.single-setup,.dialog) input::placeholder,body .single-setup textarea::placeholder{color:#777b87}
body .auth-main{padding-block:32px}
body .auth .auth-box{max-width:384px}
body .auth-box:has(#auth-form) .auth-brand{margin:0 auto 30px;text-align:center}
body .auth .auth-brand .logo{display:inline-flex;align-items:center;flex-direction:row;gap:6px;font-size:38px;line-height:1.12;letter-spacing:-2px}
body .auth .auth-brand .logo .brand-name{display:inline}
body .auth .auth-brand .logo .brand-mark{width:46px;height:46px}
body .auth .auth-box .auth-brand p{font-size:16px;letter-spacing:-.2px;color:var(--muted);margin:10px 0 0;display:block}
body .auth .auth-help{display:block;margin:12px auto 0;min-height:44px;font-size:14px}
body .auth-footer{padding-block:12px calc(16px + env(safe-area-inset-bottom))}
body .auth-box .field,body .single-setup .field{gap:8px;margin-bottom:18px}
body .single-setup .setup-section{padding-block:22px}
body .single-setup .setup-section:first-child{padding-top:4px}
body .single-setup .setup-section h2{font-size:20px;letter-spacing:-.6px;display:flex;align-items:center;gap:10px;margin:0 0 18px}
body .single-setup .setup-section h2:before{content:"";height:18px;width:4px;border-radius:5px;background:var(--red)}
body .single-setup .photo-slot{background:var(--soft);border-radius:16px}
body .single-setup .food-textarea{min-height:92px;height:104px;resize:vertical}
body .single-setup .choice button[aria-pressed=true]{color:#be1033;background:#fff1f3;border-color:var(--red)}
body .single-setup .setup-section :is(input,textarea,button){scroll-margin-top:calc(var(--header-height) + 16px)}
body .single-setup .field:has([aria-invalid=true]) :is(input,textarea){border-color:var(--red)}
body .single-setup .field-error{color:#bf1734;font-size:14px;line-height:1.4;margin:0}
body .single-setup .photo-status{display:flex;align-items:center;justify-content:space-between;gap:12px}
.photo-status small{font-size:13px;color:var(--muted);font-variant-numeric:tabular-nums}
body .profile-visual{border-radius:21px}
body .profile-visual .profile-caption h2{font-size:clamp(24px,6vw,28px);letter-spacing:-.9px;line-height:1.15}
body .profile-card .photo-bars{gap:5px;padding:13px 0}
body .profile-card .photo-bar{width:18px;border-radius:8px;background:#dcdde3}
body .profile-card .photo-bar.active{width:28px;background:var(--red)}
body .discover-page .profile-card .profile-body.taste-list{padding:0;border:0;gap:0}
body .discover-page .profile-card .profile-body.taste-list .taste-row:nth-child(n){grid-template-columns:36px minmax(0,1fr);gap:2px 12px;align-items:center;padding:14px 0}
body .discover-page .profile-card .profile-body.taste-list .taste-row svg{grid-row:1/3;align-self:start;width:36px;height:36px;box-sizing:border-box;padding:7px;color:#40434e;background:var(--soft);border-radius:12px}
body .discover-page .profile-card .profile-body.taste-list .taste-row h3{font-size:14px;line-height:1.3}
body .discover-page .profile-card .profile-body.taste-list .taste-row:nth-child(n) p{font-weight:600;line-height:1.4;letter-spacing:-.2px}
body .app .quiet-hero{background:white;border-color:var(--line);padding:clamp(18px,5vw,28px)}
body .quiet-hero .quiet-art{margin-bottom:16px}
body .quiet-hero p{line-height:1.5;color:var(--muted);max-width:31ch;margin:10px auto 22px}
body .app .pair-launch{border-radius:20px;gap:14px;padding:16px}
body .app .plus-link{padding:17px;gap:8px}
body .app .liked-grid{gap:12px}
body .app .liked-caption{padding:14px}
body .dialog #location-form .radius-block{background:white;border:1px solid var(--line);border-radius:16px;padding:16px}
body .dialog .filters-title h2,body .dialog>h2,body .dialog .snack-head h2{font-size:23px;line-height:1.2;letter-spacing:-.7px}
body .dialog .pass-card .plus-benefits{display:grid;gap:16px;padding:6px 0;border:0}
body .dialog .pass-card .plus-benefits li{padding:0 0 0 13px;border:0;border-left:3px solid var(--red);margin:0;display:block}
body .pass-card .plus-benefits li span{display:block;margin-top:4px;line-height:1.4}
body .app.settings .settings-group:not(.plan-info){border:1px solid var(--line);border-radius:18px;padding:0 16px;margin-bottom:16px;overflow:hidden}
body .app.settings .settings-group:not(.plan-info)>h2{font-size:18px;letter-spacing:-.4px;margin:16px 0 4px;line-height:1.3}
body .settings-group .setting-row{line-height:1.35;gap:12px}
body .settings-group .setting-row:last-child{border-bottom:0}
body .app.settings .setting-row .row-arrow{margin-left:auto;color:var(--muted)}
body .settings-group .setting-row>.setting-symbol{width:21px;height:21px;flex:none;stroke:currentColor;fill:none;stroke-linecap:round;stroke-linejoin:round;stroke-width:1.8}
body .app.settings .plan-info{margin-bottom:18px}
body .app.settings .settings-group>p{padding-bottom:6px;line-height:1.45}
body .app.settings .settings-group>p:last-child{padding-bottom:16px}
body .match-search{display:flex;gap:9px;align-items:center;background:var(--soft);padding:0 14px;margin:4px 0 8px;border-radius:15px;border:1px solid transparent}
body .match-search:focus-within{background:white;border-color:var(--red)}
body .match-search svg{width:21px;height:21px;color:var(--muted);stroke:currentColor;stroke-width:2;fill:none}
body .app .match-search input{min-width:0;width:100%;height:46px;background:none;padding:0;border:0;outline:0;box-shadow:none}
body .match-row[hidden]{display:none}
body .app .conversation-list .match-row{border-bottom:1px solid var(--line)}
body .app .conversation-list .match-row:last-child{border:0}
body .app .conversation-list .chat-link{border:0;gap:10px}
body .app .conversation-list .avatar-link{border:0}
body .app .conversation-list .chat-link strong{font-size:17px;letter-spacing:-.3px}
body .app .conversation-list .snippet{font-size:15px;color:var(--muted)}
.snippet .draft-marker{color:var(--red);font-weight:600}
body .conversation .thread-planner{gap:8px;padding-block:10px}
body .conversation .thread-planner button:not(.date-summary){flex:1;min-width:0;padding-inline:6px;display:flex;justify-content:center;align-items:center;background:var(--soft);color:var(--ink);border-radius:14px;gap:6px}
body .conversation .thread-planner button[data-action=propose-meetup]{background:#fff0f3;color:#c41738}
body .conversation .thread-planner .presence:empty{display:none}
body .conversation .bubble{max-width:84%;padding:11px 14px;line-height:1.45;font-size:16px;overflow-wrap:anywhere}
body .conversation .bubble:not(.mine){background:#f1f2f6;color:var(--ink)}
body .conversation .bubble time{font-size:11px;font-variant-numeric:tabular-nums;margin-top:4px}
body .conversation .chat-day{align-self:center;font-weight:600;font-size:12px;color:var(--muted);padding:8px 0}
body .conversation .chat-form .input{background:var(--soft);border:1px solid transparent;padding-inline:16px}
body .conversation .chat-form .input:focus{background:white;border-color:var(--red)}
body .conversation .chat-form:has(input:placeholder-shown) button.btn{background:#eceef3;color:#767b88;box-shadow:none}
body .conversation .chat-form:has(input:placeholder-shown) button.btn svg{stroke:currentColor}
body .dialog input,body .dialog textarea{scroll-margin:16px}
body .conversation .meetup-card{border-radius:18px;line-height:1.4}
body .app .empty-search{padding:16px 0;font-size:15px}
body .auth-box #auth-form button[type=submit]:disabled{cursor:wait}
body .app .match-search+.empty-search[hidden]{display:none}
body .app .conversation-list .match-row[hidden]{display:none}
body .app .conversation-list h2{margin-top:18px}
body .single-setup .setup-section+.setup-section{margin-top:0}
body .single-setup .photo-status small{font-weight:500}
body .top .header-actions .location-filter[data-active=true]:after{right:8px;top:7px}
body .dialog .pass-card .plus-benefits li+li{border-top:0}
body .dialog-bg .dialog{scrollbar-width:none}
@media(max-width:360px){
 body .conversation .thread-planner button:not(.date-summary){font-size:13px}
 body .dialog #location-form .radius-block{padding:12px}
 body .app .liked-caption{padding:10px}
}
</style>
</head><body><div id="root"><div class="launch-icon"><img src="favicon.svg" width="112" height="112" alt="FoodDate"></div></div><div id="overlay"></div><div id="toast" hidden class="toast" role="status"></div>
<script>
// The iOS standalone viewport can begin below the status bar.
(()=>{
 const launch=document.querySelector('.launch-icon');
 if(!launch)return;
 const viewport=window.visualViewport;
 function centerLaunch(){
  if(!launch.isConnected){
   viewport?.removeEventListener('resize',centerLaunch);
   window.removeEventListener('resize',centerLaunch);
   return;
  }
  const standalone=navigator.standalone||window.matchMedia?.('(display-mode: standalone)').matches;
  const top=viewport?.offsetTop||0,height=viewport?.height||innerHeight;
  const gap=screen.height-innerHeight;
  const inset=standalone&&screen.height>screen.width&&gap>0&&gap<=80?gap:0;
  launch.style.top=(top-inset)+'px';
  launch.style.height=(height+inset)+'px';
 }
 centerLaunch();
 viewport?.addEventListener('resize',centerLaunch);
 window.addEventListener('resize',centerLaunch);
})();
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

const ico={share:'<path d="M12 14V2.5M8 6.5l4-4 4 4M7 10H6a2 2 0 0 0-2 2v7a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-7a2 2 0 0 0-2-2h-1" />',settings:'<path d="M10 2.5h4l.55 2.3 1.93 1.12 2.28-.69 2 3.47-1.72 1.61v3.38l1.72 1.61-2 3.47-2.28-.69-1.93 1.12L14 21.5h-4l-.55-2.3-1.93-1.12-2.28.69-2-3.47 1.72-1.61v-3.38L3.24 8.7l2-3.47 2.28.69 1.93-1.12Z"/><circle cx="12" cy="12" r="3.3"/>',pin:'<path d="M20 10c0 5-8 11-8 11S4 15 4 10a8 8 0 1 1 16 0Z"/><circle cx="12" cy="10" r="2.5"/>',discover:'<circle cx="10.5" cy="10.5" r="7.5"/><path d="M16 16l5.5 5.5"/>',filters:'<path d="M3 7h4m4 0h10M3 17h10m4 0h4"/><circle cx="9" cy="7" r="2"/><circle cx="15" cy="17" r="2"/>',matches:'<path d="M3 6.5A3.5 3.5 0 0 1 6.5 3h7A3.5 3.5 0 0 1 17 6.5v4a3.5 3.5 0 0 1-3.5 3.5H8l-5 3V6.5Z"/><path d="M20 8.5a3.6 3.6 0 0 1 1.5 3v9.7L17 18.5h-5a3.5 3.5 0 0 1-3.2-2"/>',profile:'<circle cx="12" cy="8" r="3.5"/><path d="M5 21v-2a7 7 0 0 1 14 0v2"/>',heart:'<path d="M12 21s-8-4.9-8-11a4.8 4.8 0 0 1 8-3.5A4.8 4.8 0 0 1 20 10c0 6.1-8 11-8 11Z"/>',x:'<path d="m6 6 12 12M18 6 6 18"/>',send:'<path d="m3 11 18-8-8 18-2-8-8-2Z"/><path d="m11 13 10-10"/>'};
const icon=n=>`<span class="icon"><svg viewBox="0 0 24 24" aria-hidden="true">${ico[n]||''}</svg></span>`;
const payLabels={pay:'I like to pay',notpay:'I prefer my date to pay',any:'Doesn’t matter'};
const genderLabels={woman:'Woman',man:'Man',nonbinary:'Non-binary',other:'Other',all:'Everyone'};



let signupOpen=false, credentials={email:'',password:'',consent:false}, setupBusy=false, photoBusy=false;
const blank=()=>({name:'',birthdate:'',gender:'',want:'',country:'',city:'',likes:[],dislikes:[],pay:'',photos:[]});
const countries=["Afghanistan", "Albania", "Algeria", "American Samoa", "Andorra", "Angola", "Anguilla", "Antarctica", "Antigua & Barbuda", "Argentina", "Armenia", "Aruba", "Australia", "Austria", "Azerbaijan", "Åland Islands", "Bahamas", "Bahrain", "Bangladesh", "Barbados", "Belarus", "Belgium", "Belize", "Benin", "Bermuda", "Bhutan", "Bolivia", "Bosnia & Herzegovina", "Botswana", "Bouvet Island", "Brazil", "British Indian Ocean Territory", "British Virgin Islands", "Brunei", "Bulgaria", "Burkina Faso", "Burundi", "Cabo Verde", "Cambodia", "Cameroon", "Canada", "Caribbean Netherlands", "Cayman Islands", "Central African Republic", "Chad", "Chile", "China", "Christmas Island", "Cocos (Keeling) Islands", "Colombia", "Comoros", "Cook Islands", "Costa Rica", "Côte d’Ivoire", "Croatia", "Cuba", "Curaçao", "Cyprus", "Czechia", "Democratic Republic of the Congo", "Denmark", "Djibouti", "Dominica", "Dominican Republic", "Ecuador", "Egypt", "El Salvador", "Equatorial Guinea", "Eritrea", "Estonia", "Eswatini", "Ethiopia", "Falkland Islands", "Faroe Islands", "Fiji", "Finland", "France", "French Guiana", "French Polynesia", "French Southern Territories", "Gabon", "Gambia", "Georgia", "Germany", "Ghana", "Gibraltar", "Greece", "Greenland", "Grenada", "Guadeloupe", "Guam", "Guatemala", "Guernsey", "Guinea", "Guinea-Bissau", "Guyana", "Haiti", "Heard & McDonald Islands", "Honduras", "Hong Kong", "Hungary", "Iceland", "India", "Indonesia", "Iran", "Iraq", "Ireland", "Isle of Man", "Israel", "Italy", "Jamaica", "Japan", "Jersey", "Jordan", "Kazakhstan", "Kenya", "Kiribati", "Kosovo", "Kuwait", "Kyrgyzstan", "Laos", "Latvia", "Lebanon", "Lesotho", "Liberia", "Libya", "Liechtenstein", "Lithuania", "Luxembourg", "Macao", "Madagascar", "Malawi", "Malaysia", "Maldives", "Mali", "Malta", "Marshall Islands", "Martinique", "Mauritania", "Mauritius", "Mayotte", "Mexico", "Micronesia", "Moldova", "Monaco", "Mongolia", "Montenegro", "Montserrat", "Morocco", "Mozambique", "Myanmar", "Namibia", "Nauru", "Nepal", "Netherlands", "New Caledonia", "New Zealand", "Nicaragua", "Niger", "Nigeria", "Niue", "Norfolk Island", "North Korea", "North Macedonia", "Northern Mariana Islands", "Norway", "Oman", "Pakistan", "Palau", "Palestine", "Panama", "Papua New Guinea", "Paraguay", "Peru", "Philippines", "Pitcairn Islands", "Poland", "Portugal", "Puerto Rico", "Qatar", "Republic of the Congo", "Réunion", "Romania", "Russia", "Rwanda", "Samoa", "San Marino", "Saudi Arabia", "São Tomé & Príncipe", "Senegal", "Serbia", "Seychelles", "Sierra Leone", "Singapore", "Sint Maarten", "Slovakia", "Slovenia", "Solomon Islands", "Somalia", "South Africa", "South Georgia & South Sandwich Islands", "South Korea", "South Sudan", "Spain", "Sri Lanka", "St. Barthélemy", "St. Helena", "St. Kitts & Nevis", "St. Lucia", "St. Martin", "St. Pierre & Miquelon", "St. Vincent & Grenadines", "Sudan", "Suriname", "Svalbard & Jan Mayen", "Sweden", "Switzerland", "Syria", "Taiwan", "Tajikistan", "Tanzania", "Thailand", "Timor-Leste", "Togo", "Tokelau", "Tonga", "Trinidad & Tobago", "Tunisia", "Turkmenistan", "Turks & Caicos Islands", "Tuvalu", "Türkiye (Turkey)", "U.S. Outlying Islands", "U.S. Virgin Islands", "Uganda", "Ukraine", "United Arab Emirates", "United Kingdom", "United States", "Uruguay", "Uzbekistan", "Vanuatu", "Vatican City", "Venezuela", "Vietnam", "Wallis & Futuna", "Western Sahara", "Yemen", "Zambia", "Zimbabwe"].filter(c=>!['Antarctica','Bouvet Island','Heard & McDonald Islands','U.S. Outlying Islands'].includes(c));
function toast(t){const el=document.getElementById('toast');el.textContent=t;el.hidden=false;clearTimeout(toastTimer);toastTimer=setTimeout(()=>el.hidden=true,3300)}
function error(t){const n=document.getElementById('notice');if(n)n.textContent=t;else toast(t)}
function avatar(p){
 return `<div class="avatar">${E(p?.name?.[0]||'?')}${p?.photos?.[0]&&imgURL(p.photos[0])?`<img src="${imgURL(p.photos[0])}" alt="" onerror="this.remove()">`:''}</div>`}
function scheduleHeartbeat(){
 setTimeout(()=>{
  const mark=root.querySelector('.top .brand-mark');
  if(mark&&!document.hidden&&!root.inert&&!reduceMotion()){
   mark.classList.add('pulse');
   setTimeout(()=>mark.classList.remove('pulse'),650);
  }
  scheduleHeartbeat();
 },18000+Math.random()*27000);
}
scheduleHeartbeat();
function logo(label='FoodDate'){return '<span class="logo"><svg class="brand-mark" viewBox="0 0 128 128" aria-hidden="true"><path fill="#db1939" d="M64 32C47 4 10 16 10 46C10 70 35 92 60 111Q64 114 68 111C93 92 118 70 118 46C118 16 81 4 64 32Z"/><g transform="translate(64 63)" fill="white"><g transform="rotate(-42)"><path d="M-9-26H9V-23Q9-18 4-16Q2.5-15 2.5-12L4 28A4 4 0 0 1-4 28L-2.5-12Q-2.5-15-4-16Q-9-18-9-23Z"/><path d="M-7-25V-38M0-25V-38M7-25V-38" fill="none" stroke="white" stroke-width="4" stroke-linecap="round"/></g><path transform="rotate(42)" d="M0-40C-5.6-40-10-32-10-25C-10-20-7-17-4-16Q-2.5-15-2.5-12L-4 28A4 4 0 0 0 4 28L2.5-12Q2.5-15 4-16C7-17 10-20 10-25C10-32 5.6-40 0-40Z"/></g></svg><span class="brand-name">'+E(label)+'</span></span>'}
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
function invitationBadge(){
 return invitationCount?`<span class="invitation-badge" aria-label="${invitationCount} pending date invitations">${invitationCount}</span>`:'';
}
function signalInvites(dates){
 if(!dates||!user)return;
 invitationCount=dates.filter(d=>d.status==='pending'&&d.proposer!==user.id&&Date.parse(d.meeting_at)>Date.now()).length;
 const tab=root.querySelector('.nav [data-value="matches"]');
 if(tab){tab.querySelector('.invitation-badge')?.remove();tab.insertAdjacentHTML('beforeend',invitationBadge())}
}
async function refreshInvites(){
 if(page==='matches')return;
 const owner=user.id,n=++invitationRequest;
 const dates=await upcomingDates().catch(()=>null);
 if(owner===user?.id&&n===invitationRequest&&page!=='matches')signalInvites(dates);
}
function clearAlerts(){
 invitationCount=0;invitationRequest++;
 alertRequest++;alertOwner='';alerts=[];alertRead=new Set();alertLoaded=false;
}
async function refreshAlerts(){
 if(!user||!profile||document.hidden)return;
 const owner=user.id;
 if(alertOwner!==owner){
  clearAlerts();alertOwner=owner;
  try{alertRead=new Set(JSON.parse(localStorage.getItem('fooddate-read-'+owner)||'[]'))}catch{}
 }
 void refreshInvites();
 const request=++alertRequest;
 try{
  const rows=await rpc('my_alerts');
  if(request!==alertRequest||user?.id!==owner||!Array.isArray(rows))return;
  const previous=new Set(alerts.map(alertKey));
  alerts=rows;
  for(const a of alerts)if(a.kind==='message'&&page==='matches'&&a.chat===currentMatch&&!document.hidden)alertRead.add(alertKey(a));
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
const moreIcon='<svg viewBox="0 0 24 24" aria-hidden="true" fill="currentColor"><circle cx="5" cy="12" r="1.9"/><circle cx="12" cy="12" r="1.9"/><circle cx="19" cy="12" r="1.9"/></svg>';
const rowArrow='<svg class="row-arrow" viewBox="0 0 24 24" aria-hidden="true"><path d="m9 5 7 7-7 7"/></svg>';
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
 if(page==='settings')return '';
 if(page==='profile')return `<button type="button" class="story-launch" data-action="story" aria-label="Create Instagram Story" title="Create Instagram Story">${icon('share')}</button><button type="button" class="settings-wheel" data-action="settings" aria-label="Settings" title="Settings">${icon('settings')}</button>`;
 if(page!=='discover')return '';
 const count=activeFilters(discoverFilters());
 return `<button class="location-filter" aria-label="Discover filters${count?', '+count+' active':''}" data-active="${!!count}" data-action="location">${icon('filters')}</button>`;
}
let settingsOrigin='profile';
function top(setup=false){const active=page==='settings'?settingsOrigin:page;return `<header class="top">${logo()}${setup?'':`<nav class="nav" aria-label="Main navigation">${['discover','likes','matches','profile'].map(n=>`<button aria-current="${active===n?'page':'false'}" class="${active===n?'active':''}" data-action="nav" data-value="${n}"><span class="nav-content">${icon(n==="likes"?"heart":n)}${n[0].toUpperCase()+n.slice(1)}</span>${n==='matches'?invitationBadge():''}</button>`).join('')}</nav><div class="header-actions">${headerAction()}</div>`}</header>`}
function renderAuth(){root.innerHTML=`<main class="auth"><section class="auth-main"><div class="auth-box"><div class="auth-brand">${logo()}<p>Meet over a meal.</p></div><form id="auth-form"><div class="field"><label for="email">Email address</label><input id="email" name="email" type="email" autocomplete="email" placeholder="you@example.com" required></div><div class="field"><label for="password">Password</label><div class="password-wrap"><input id="password" name="password" type="password" autocomplete="current-password" placeholder="Enter your password" required><button type="button" data-action="reveal" aria-controls="password" aria-label="Show password" aria-pressed="false">Show</button></div></div><div id="notice" class="notice" role="alert"></div><button class="btn full" type="submit">Log in</button></form><button class="btn secondary full" data-action="start-signup">Create account</button><button type="button" class="auth-help" data-action="forgot-password">Forgot password?</button><!--mobile-notice--></div></section><footer class="auth-footer">${legalLinks()}</footer></main>`}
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
function renderSetup(){const scroll=root.querySelector('.setup')?window.scrollY:0;root.innerHTML=`${editing?`<header class="conversation-head settings-head edit-head"><button type="button" class="thread-back" data-action="cancel-edit" aria-label="Back to settings">${rowArrow}</button><h1>Edit profile</h1></header><main class="setup single-setup profile-editor">`:`${top(true)}<main class="setup single-setup"><div class="setup-header"><h1>Create your profile</h1><button data-action="exit-setup" class="btn ghost">Cancel</button></div>`}<form id="setup-form" novalidate>${signupOpen&&!user?`<section class="setup-section" aria-labelledby="setup-account"><h2 id="setup-account">Account</h2><div class="field"><label for="signup-email">Email address</label><input id="signup-email" data-credential="email" type="email" autocomplete="email" value="${E(credentials.email)}" placeholder="you@example.com" required></div><div class="field"><label for="signup-password">Password</label><div class="password-wrap"><input id="signup-password" data-credential="password" type="password" autocomplete="new-password" minlength="8" placeholder="At least 8 characters" required><button type="button" data-action="reveal" aria-controls="signup-password" aria-label="Show password" aria-pressed="false">Show</button></div></div></section>`:''}<section class="setup-section" aria-labelledby="${editing?'setup-photos':'setup-about'}">${editing?'<h2 id="setup-photos">Photos</h2>':`<h2 id="setup-about">About you</h2><div class="field-label photo-status">Profile photos<small aria-live="polite">${draft.photos.filter(Boolean).length} of 3 added</small></div>`}<div class="photos">${[0,1,2].map(i=>`<div class="photo-slot" ${draft.photos[i]?'':'data-action="photo"'} data-index="${i}" ${draft.photos[i]?'':'role="button" tabindex="0"'}>${draft.photos[i]?`<img src="${imgURL(draft.photos[i])}" alt="Profile photo ${i+1}">${i===0?'<span class="photo-primary">Main</span>':`<button type="button" class="photo-primary" data-action="make-main" data-index="${i}" aria-label="Use photo ${i+1} as main photo">Set main</button>`}<button type="button" class="replace-photo" data-action="photo" data-index="${i}" aria-label="Replace photo ${i+1}">${editing?'<svg aria-hidden="true" width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"><path d="m4 16 13-13 4 4-13 13-5 1zM14 6l4 4"/></svg>':'Replace'}</button>`:'<span class="plus">+</span><span>Add photo</span>'}</div>`).join('')}</div><input id="photo-input" type="file" accept="image/*" hidden>${editing?'</section><section class="setup-section" aria-labelledby="setup-about"><h2 id="setup-about">About you</h2>':''}${setupField('name','First name','text','maxlength="40" autocomplete="given-name"')}<div class="field"><label for="birthdate">Date of birth</label><input id="birthdate" type="date" autocomplete="bday" data-field="birthdate" min="${birthLimit(121,1)}" max="${birthLimit(18)}" value="${E(draft.birthdate||'')}" aria-describedby="age-hint" required><small class="muted" id="age-hint" aria-live="polite">${birthHint(draft.birthdate)}</small></div><div class="field-label">Gender</div>${choice('gender',Object.fromEntries(Object.entries(genderLabels).filter(([k])=>k!=='all')))}</section><section class="setup-section" aria-labelledby="setup-food"><h2 id="setup-food">Food &amp; drink</h2><div class="field"><label for="favorite-food">What is your favourite food?</label><textarea id="favorite-food" data-field="favoriteFood" class="food-textarea" maxlength="1000" placeholder="I love homemade pasta, sushi and a good coffee…" rows="4">${E((draft.likes||[]).join(', '))}</textarea></div><div class="field"><label for="disliked-food">What food do you not like at all?</label><textarea id="disliked-food" data-field="dislikedFood" class="food-textarea" maxlength="1000" placeholder="Seafood, mushrooms, olives…" rows="4">${E((draft.dislikes||[]).join(', '))}</textarea></div></section><section class="setup-section" aria-labelledby="setup-dating"><h2 id="setup-dating">Dating preferences</h2>${locationField('country')}${locationField('city')}<div class="field-label">Who should pay for the date?</div>${choice('pay',payLabels)}<div class="field-label">Who would you like to date?</div>${choice('want',genderLabels)}</section>${signupOpen&&!user?`<div class="consent"><input id="signup-consent" type="checkbox" data-credential="consent" aria-labelledby="signup-consent-text" ${credentials.consent?'checked':''} required><span id="signup-consent-text"><label for="signup-consent">I am 18 or older and agree to the</label> <button type="button" class="safety-link" data-action="legal" data-value="terms">terms</button> <label for="signup-consent">and acknowledge the</label> <button type="button" class="safety-link" data-action="legal" data-value="privacy">privacy policy</button>.</span></div>`:''}<div id="notice" class="notice" role="alert"></div><button type="submit" class="btn full setup-submit">${editing?'Save changes':signupOpen&&!user?'Create account':'Start discovering'}</button></form></main>`;bindLocations();const pass=root.querySelector('#signup-password');if(pass)pass.value=credentials.password;if(scroll)window.scrollTo(0,scroll)}
function validateSetup(){if(signupOpen&&!user){const email=document.getElementById('signup-email');if(!credentials.email.trim()||!email?.validity.valid)return ['Enter a valid email address.','#signup-email'];if(credentials.password.length<8)return ['Choose a password with at least 8 characters.','#signup-password'];}if(draft.name.trim().length>40)return ['Use up to 40 characters for your name.','#name'];if(!draft.name.trim())return ['Enter your first name.','#name'];if(!validBirthdate(draft.birthdate))return ['Enter a valid birthdate. You must be 18 to 120 years old.','#birthdate'];if(!draft.gender)return ['Choose your gender.','[data-field="gender"]'];if(draft.photos.length!==3)return ['Add all 3 profile photos.','.photo-slot[data-action]'];if(!(draft.likes||[]).some(x=>x.trim()))return ['Tell us what you like to eat or drink.','#favorite-food'];if(!countries.includes(draft.country)||document.getElementById('country').value!==draft.country)return ['Select a country from the list.','#country'];if(draft.city.trim().length>80)return ['Use up to 80 characters for your city.','#city'];if(!draft.city.trim())return ['Select a city from the dropdown.','#city'];if(draft.likes.join(', ').trim()===draft.dislikes.join(', ').trim())return ['Choose different foods for likes and dislikes.','#favorite-food'];if(!draft.pay)return ['Choose your payment preference.','[data-field="pay"]'];if(!draft.want)return ['Choose who you would like to date.','[data-field="want"]'];if(signupOpen&&!user&&!credentials.consent)return ['Confirm your age and acknowledge the terms and privacy policy.','#signup-consent'];return null}
function setupError(msg,selector){
 const field=document.querySelector(selector);
 const group=field?.closest('.field');
 if(group&&field.matches('input,textarea')){
  const note=document.createElement('p');
  note.className='field-error';note.id='invalid-'+field.id;note.setAttribute('role','alert');note.textContent=msg;
  group.querySelector('.field-error')?.remove();group.append(note);
  field.setAttribute('aria-invalid','true');field.setAttribute('aria-errormessage',note.id);
  field.addEventListener('input',()=>{field.removeAttribute('aria-invalid');field.removeAttribute('aria-errormessage');note.remove()},{once:true});
 }else{error(msg);toast(msg)}
 field?.scrollIntoView({block:'center'});field?.focus({preventScroll:true});
}
function personCard(p,own=false){const photos=(p.photos||[]).map(imgURL).filter(Boolean),idx=Math.max(0,Math.min(photoIndex,Math.max(0,photos.length-1)));return `<article class="profile-card" id="swipe-card"><div class="profile-visual" data-gallery data-count="${photos.length}" data-index="${idx}" role="region" aria-label="${E(p.name)}’s photos" ${photos.length>1?'tabindex="0"':''}><div class="profile-photo"><div class="photo-track" style="--position:${-100*idx}%">${(photos.length?photos:['']).map((src,i)=>`<div class="photo-slide" style="left:${100*i}%;width:100%" aria-hidden="${i!==idx}"><span class="avatar-fallback">${icon('profile')}<span>${src?'Photo unavailable':'No photo yet'}</span></span>${src?`<img style="visibility:hidden" onload="this.style.visibility='visible'" src="${src}" alt="${E(p.name)} — photo ${i+1}" draggable="false" ${i===idx?'fetchpriority="high"':''} onerror="this.remove()">`:''}</div>`).join('')}</div></div><div class="profile-caption"><div class="identity-line"><h2>${E(p.name)}, ${E(p.birthdate?yearsOld(p.birthdate):p.age)}</h2></div></div><div class="portrait-tools">${own?'':`<button class="profile-options" data-action="safety" aria-label="Report or block profile">${moreIcon}</button>`}</div></div>${photos.length>1?`<div class="photo-bars"><span class="sr-only" aria-live="polite" aria-atomic="true">Photo ${idx+1} of ${photos.length}</span>${photos.map((_,i)=>`<span aria-hidden="true" class="photo-bar${idx===i?' active':''}"></span>`).join('')}</div>`:''}<div class="profile-body taste-list">
 ${tasteRow('location','Location',[p.city,p.country])}
 ${tasteRow('favourites','Favourites',p.likes)}
 ${tasteRow('avoid','Not for me',p.dislikes)}
 ${tasteRow('bill','Who pays?',[payLabels[p.pay]])}
 ${p.gender&&p.gender!=='all'?tasteRow('gender','Gender',[genderLabels[p.gender]]):''}
 ${tasteRow('interest','Interested in',[genderLabels[p.want]||(p.fictional?genderLabels.all:'')])}
 </div></article>`}
function tasteRow(kind,title,values){
 const text=(values||[]).filter(Boolean).join(', ').trim();
 if(!text)return '';
 const paths={
 interest:'M12 21 3.5 12.5a5.6 5.6 0 0 1 8-8l.5.5.5-.5a5.6 5.6 0 0 1 8 8Z',
 gender:'M16 7a4 4 0 1 1-8 0 4 4 0 1 1 8 0ZM4 21v-1a8 6 0 0 1 16 0v1',
 location:'M20 10c0 5-8 12-8 12S4 15 4 10a8 8 0 1 1 16 0ZM15 10a3 3 0 1 1-6 0 3 3 0 1 1 6 0Z',
 favourites:'M3 11h18a9 9 0 0 1-18 0ZM8 21h8M8 7c-2-2 2-2 0-4M13 7c-2-2 2-2 0-4M18 7c-2-2 2-2 0-4',
 avoid:'M5.64 5.64a9 9 0 1 0 12.72 12.72A9 9 0 0 0 5.64 5.64ZM6 6l12 12',
 bill:'M5 3h14v18l-3.5-2-3.5 2-3.5-2L5 21ZM9 8h6M9 12h6'
 };
 return `<section class="taste-row${text.length>55?' wide':''}"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="${paths[kind]}"/></svg><h3>${E(title)}</h3><p>${E(text)}</p></section>`;
}
// Keep unrelated photos out of the compositor during a swipe.
function visiblePhotos(track,from,to=from){
 const low=Math.floor(Math.min(from,to)),high=Math.ceil(Math.max(from,to));
 for(let i=0;i<track.children.length;i++){
  track.children[i].style.visibility=i>=low&&i<=high?'visible':'hidden';
 }
}
function showPhoto(index,gallery=overlay.querySelector('[data-gallery]')||document.querySelector('[data-gallery]')){
 if(!gallery)return;
 const n=Number(gallery.dataset.count);
 if(!n)return;
 const i=Math.max(0,Math.min(index,n-1));
 const track=gallery.querySelector('.photo-track');
 const rect=track.parentElement.getBoundingClientRect();
 const current=rect.width?(rect.left-track.getBoundingClientRect().left)/rect.width:+gallery.dataset.index;
 visiblePhotos(track,reduceMotion()?i:current,i);
 track.classList.remove('dragging');
 track.style.removeProperty('--drag');
 track.style.setProperty('--position',(-100*i)+'%');
 photoIndex=i;gallery.dataset.index=i;
 gallery.querySelectorAll('.photo-slide').forEach((el,j)=>el.setAttribute('aria-hidden',String(j!==i)));
 const bars=gallery.nextElementSibling;
 if(bars?.classList.contains('photo-bars')){
  bars.querySelectorAll('.photo-bar').forEach((bar,j)=>bar.classList.toggle('active',i===j));
  bars.querySelector('.sr-only').textContent=`Photo ${i+1} of ${n}`;
 }
}
function bindGallery(){
 const gallery=overlay.querySelector('[data-gallery]')||root.querySelector('[data-gallery]');
 if(!gallery||+gallery.dataset.count<1)return;
 const track=gallery.querySelector('.photo-track');
 const photo=gallery.querySelector('.profile-photo');
 // Decode adjacent images before revealing them, including on slow connections.
 const slides=[...track.querySelectorAll('.photo-slide')];
 visiblePhotos(track,+gallery.dataset.index);
 track.addEventListener('transitionend',event=>{
  if(event.target===track&&event.propertyName==='transform'&&!drag){
   const left=photo.getBoundingClientRect().left-track.getBoundingClientRect().left;
   if(Math.abs(left-photo.getBoundingClientRect().width*Number(gallery.dataset.index))<.5)
    visiblePhotos(track,+gallery.dataset.index);
  }
 });
 const pending=slides.map((slide,i)=>{
  const img=slide.querySelector('img');
  if(!img?.decode)return null;
  img.loading='eager';
  return img.decode().catch(()=>{}).then(()=>{pending[i]=null});
 });
 let intent=0;
 const step=direction=>{
  const request=++intent;
  const index=+gallery.dataset.index;
  const next=Math.max(0,Math.min(index+direction,slides.length-1));
  if(next===index){showPhoto(index,gallery);return}
  const reveal=()=>{
   if(request!==intent||!gallery.isConnected||+gallery.dataset.index!==index)return;
   countClick(direction>0?'photo-next':'photo-prev',overlay.contains(gallery));
   showPhoto(next,gallery);
  };
  if(pending[next]){showPhoto(index,gallery);pending[next].then(reveal)}
  else reveal();
 };
 gallery.addEventListener('keydown',e=>{
  if(e.key==='ArrowLeft'||e.key==='ArrowRight'){
   e.preventDefault();clearTap();paint(1,0,0);step(e.key==='ArrowRight'?1:-1);
  }
 });
 let drag=null,pinch=null,tap=null,z=1,tx=0,ty=0;
 function clearTap(){if(tap)clearTimeout(tap.timer);tap=null}
 function paint(scale,x,y){
  const img=slides[+gallery.dataset.index]?.querySelector('img');
  if(!img)return;
  z=Math.max(1,Math.min(4,scale));
  const r=photo.getBoundingClientRect();
  const bound=(v,size)=>Math.sign(v)*Math.min(Math.abs(v),size*(z-1)/2);
  tx=bound(x,r.width);ty=bound(y,r.height);
  img.style.transform=z===1?'':'translate3d('+tx+'px,'+ty+'px,0) scale('+z+')';
  photo.style.touchAction=z===1?'':'none';
 }
 function focusZoom(x,y,scale){
  const r=photo.getBoundingClientRect(),k=Math.min(4,Math.max(1,scale))/z;
  paint(z*k,tx*k+(x-r.left-r.width/2)*(1-k),ty*k+(y-r.top-r.height/2)*(1-k));
 }
 function tapPhoto(x,y,dir){
  if(z>1){paint(1,0,0);return}
  if(tap&&Math.hypot(tap.x-x,tap.y-y)<36){
   clearTap();focusZoom(x,y,2.4);return;
  }
  clearTap();
  tap={x,y,timer:setTimeout(()=>{tap=null;if(gallery.isConnected&&!drag&&!pinch&&z===1)step(dir)},250)};
 }
 function fingers([a,b]){
  const r=photo.getBoundingClientRect();
  return {x:(a.clientX+b.clientX-r.width)/2-r.left,y:(a.clientY+b.clientY-r.height)/2-r.top,
   d:Math.max(1,Math.hypot(a.clientX-b.clientX,a.clientY-b.clientY)),z,tx,ty};
 }
 photo.addEventListener('wheel',e=>{
  if(!e.ctrlKey)return;
  e.preventDefault();clearTap();focusZoom(e.clientX,e.clientY,z*Math.exp(-e.deltaY*.01));
 },{passive:false});
 function cancel(){
  if(!drag)return;
  const moved=drag.horizontal;drag=null;
  if(moved)step(0);
 }
 // Lock the gesture early. Let the browser handle vertical movement and momentum.
 const sideways=(x,y)=>Math.abs(x)>Math.abs(y);
 function begin(id,x,y){
  if(loading)return;
  intent++;
  const rect=photo.getBoundingClientRect();
  drag={id,x,y,tx,ty,width:rect.width,mid:rect.left+rect.width/2,horizontal:false};
 }
 function move(id,x,y){
  if(!drag||drag.id!==id)return;
  const dx=x-drag.x,dy=y-drag.y;
  if(Math.hypot(dx,dy)>=9)clearTap();
  if(z>1){paint(z,drag.tx+dx,drag.ty+dy);return}
  if(!drag.horizontal){
   if(Math.max(Math.abs(dx),Math.abs(dy))<9)return;
   if(!sideways(dx,dy)){cancel();return}
   drag.horizontal=true;
   // Continue from the visible position if the last slide is still moving.
   drag.origin=track.getBoundingClientRect().left-photo.getBoundingClientRect().left+drag.width*Number(gallery.dataset.index);
   track.classList.add('dragging');
  }
  const index=Number(gallery.dataset.index);
  const min=index===slides.length-1||pending[index+1]?0:-drag.width;
  const max=index===0||pending[index-1]?0:drag.width;
  const offset=Math.max(min,Math.min(max,drag.origin+dx));
  if(!reduceMotion()&&drag.width){
   visiblePhotos(track,index-offset/drag.width);
   track.style.setProperty('--drag',offset+'px');
  }
 }
 function end(id,x,y){
  if(!drag||drag.id!==id)return;
  const d=drag;drag=null;
  const dx=x-d.x,dy=y-d.y;
  if(z>1&&Math.hypot(dx,dy)>=9)return;
  if(!d.horizontal&&Math.hypot(dx,dy)<9)tapPhoto(x,y,x<d.mid?-1:1);
  else if((d.horizontal||sideways(dx,dy))&&Math.abs(dx)>=Math.min(44,Math.max(24,d.width*.09)))step(dx<0?1:-1);
  else if(d.horizontal)step(0);
 }
 // Only capture two-finger zoom or an already enlarged photo.
 photo.addEventListener('touchstart',e=>{
  if(e.touches.length>=2){
   clearTap();cancel();intent++;pinch=fingers(e.touches);
   if(e.cancelable)e.preventDefault();return;
  }
  const t=e.touches[0];begin('touch'+t.identifier,t.clientX,t.clientY);
 },{passive:false});
 photo.addEventListener('touchmove',e=>{
  if(pinch&&e.touches.length>=2){
   if(e.cancelable)e.preventDefault();
   const g=fingers(e.touches),next=Math.max(1,Math.min(4,pinch.z*g.d/pinch.d));
   paint(next,g.x-(pinch.x-pinch.tx)*next/pinch.z,g.y-(pinch.y-pinch.ty)*next/pinch.z);
   return;
  }
  if(e.touches.length!==1)return;
  if(z>1&&e.cancelable)e.preventDefault();
  const t=e.touches[0];move('touch'+t.identifier,t.clientX,t.clientY);
 },{passive:false});
 photo.addEventListener('touchend',e=>{
  if(pinch){if(e.touches.length<2)pinch=null;if(z<1.05)paint(1,0,0);return}
  for(const t of e.changedTouches)end('touch'+t.identifier,t.clientX,t.clientY);
 },{passive:true});
 photo.addEventListener('touchcancel',()=>{clearTap();pinch=null;cancel()});
 photo.addEventListener('pointerdown',e=>{
  if(e.pointerType==='touch'||!e.isPrimary||e.button!==0||loading||drag)return;
  begin(e.pointerId,e.clientX,e.clientY);
  photo.setPointerCapture?.(e.pointerId);
 });
 photo.addEventListener('pointermove',e=>move(e.pointerId,e.clientX,e.clientY));
 photo.addEventListener('pointerup',e=>end(e.pointerId,e.clientX,e.clientY));
 for(const event of ['pointercancel','lostpointercapture']){
  photo.addEventListener(event,e=>{if(drag?.id===e.pointerId)cancel()});
 }
}
const nativeApp=document.documentElement.classList.contains('native-app');
let quota=null,checkoutReady=false,checkingOut=false;
// The original web_app flag enables the server-verified account pass on every platform.
async function fetchQuota(){
 const member=user?.id;
 if(!member)return;
 const result=await rpc('like_status',{web_app:true}).catch(()=>null);
 if(user?.id===member)quota=result;
}
const hasPlus=()=>!!quota?.expires&&Date.parse(quota.expires)>Date.now();
const leftToday=()=>hasPlus()?Infinity:quota?Math.max(0,(quota.daily??quota.free)-quota.used):0;
const previewPlans=[['Week','1.90'],['Month','4.90'],['Year','39.90']];
let chosenPlan=1;
function selectPlan(i){
 if((!nativeApp&&!review)||!previewPlans[i])return;
 chosenPlan=i;
 const panel=overlay.querySelector('.plus-content');
 if(panel){
  const buttons=panel.querySelectorAll('[data-action="plan-term"]');
  buttons.forEach(button=>button.setAttribute('aria-pressed',String(+button.dataset.value===i)));
  const [duration,amount]=previewPlans[i];
  panel.querySelector('.plan-summary').textContent=planSummary(duration);
  const unavailable=panel.querySelector('.btn:disabled');
  if(unavailable)unavailable.textContent='CHF '+amount+' · Coming soon';
 }
}
const planSummary=duration=>'Unlimited likes and access to everyone who liked you for 1 '+duration.toLowerCase()+'.';
function planCard(){
 if(!quota||!profile)return '';
 const [term,price]=previewPlans[chosenPlan];
 const options=previewPlans.map(([duration,amount],i)=>`<button type="button" data-action="plan-term" data-value="${i}" aria-pressed="${chosenPlan===i}"><span>1 ${duration.toLowerCase()}</span><strong><small>CHF</small> ${amount}</strong></button>`).join('');
 const offer=(nativeApp||review)?`<div class="plan-options" role="group" aria-label="Duration">${options}</div>
 <p class="plan-summary">${planSummary(term)}</p>
 ${review?'<button class="btn full" data-action="review-plan">Try FoodDate+ · No charge</button>':`<button class="btn full" disabled>CHF ${price} · Coming soon</button>`}`:
 checkoutReady?`<p class="plan-summary">${quota.days} days · One payment · No automatic renewal</p>
 <button class="btn full" data-action="buy-premium">Continue to Stripe · CHF ${(quota.cents/100).toFixed(2)}</button>`:
 '<p>Checkout is unavailable right now.</p>';
 return `<section class="pass-card" aria-label="FoodDate+">
 <h2>See who likes you. Like without limits.</h2>
 <ul class="plus-benefits"><li><strong>See who liked you</strong><span>View their photos and profiles, then like them back to match.</span></li>
 <li><strong>Unlimited likes</strong><span>Keep meeting people without waiting for a daily reset.</span></li></ul>
 ${hasPlus()?'<p>Your FoodDate+ plan is active.</p>':profile.moderation_status==='approved'?offer:'<p>Account suspended.</p>'}</section>`;
}
async function checkCheckout(){
 if(review){checkoutReady=false;return}
 checkoutReady=false;
 if(nativeApp||!user||quota?.expires||profile?.moderation_status!=='approved')return;
 const member=user.id;
 const {data,error}=await db.functions.invoke('premium',{body:{action:'availability'}});
 if(member===user?.id)checkoutReady=!error&&data?.available===true;
}
let premiumRequest=0;
async function openPremium(){
 if(!user||!profile)return;
 const owner=user.id,origin=page,request=++premiumRequest,screen=root.firstElementChild;
 const current=()=>owner===user?.id&&origin===page&&request===premiumRequest&&root.firstElementChild===screen;
 if(!review){
  if(!quota||quota.expires&&!hasPlus())await fetchQuota();
  if(!current())return;
  if(quota&&!nativeApp&&!hasPlus()&&!checkoutReady)await checkCheckout().catch(()=>{});
 }
 if(!current())return;
 if(!quota){toast('Plan information unavailable. Please try again.');return}
 dialog(premiumPanel(planCard()));
}
function premiumPanel(content){
 return `<div class="plus-top"><strong>FoodDate+</strong><button type="button" aria-label="Close FoodDate+" class="close-icon" data-action="close-dialog">${icon('x')}</button></div><div class="plus-content">${content}</div>`;
}
async function buyPremium(button){
 if(review||nativeApp||checkingOut||!checkoutReady||!quota||quota.expires)return;
 checkingOut=true;button.disabled=true;
 try{
  const {data,error}=await db.functions.invoke('premium',{body:{action:'checkout',cents:quota.cents,days:quota.days,daily:quota.premium}});
  if(error||!data?.url||new URL(data.url).origin!=='https://checkout.stripe.com')throw Error('Checkout unavailable. Refresh your plan and try again.');
  location.assign(data.url);
 }finally{checkingOut=false;button.disabled=false}
}
async function handleReturn(){
 if(nativeApp||!user)return;
 const query=new URLSearchParams(location.search),state=query.get('premium');
 if(!['success','cancel'].includes(state))return;
 const session=query.get('session_id');
 history.replaceState(null,'',location.pathname);
 if(state==='cancel')return toast('Checkout cancelled.');
 if(!/^cs_live_[a-zA-Z0-9]+$/.test(session||''))return;
 const {data,error}=await db.functions.invoke('premium',{body:{action:'verify',session}});
 await fetchQuota();render();
 toast(!error&&data?.paid&&quota?.expires?'FoodDate+ activated.':'Payment not verified yet. Check Likes before retrying.');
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
 <div class="radius-label"><label for="radius">Show people within</label><output id="radius-value" for="radius"></output></div>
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
 <div class="filters-footer"><button type="button" class="btn ghost" data-action="clear-location">Reset filters</button><button type="submit" class="btn">Apply filters</button></div></form>`);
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
 if(!layout){await navigate('discover');return}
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
 const owner=user.id,request=++viewRequest;
 await fetchQuota();
 const data=await rpc('incoming_likes',{web_app:true});
 if(request!==viewRequest||owner!==user?.id||page!=='likes')return;
 likesExpiry=Date.parse(quota?.expires)||0;
 const people=likesExpiry>Date.now()?data.people:[];
 await preparePhotos(people);
 if(request!==viewRequest||owner!==user?.id||page!=='likes')return;
 incomingTotal=data.total;candidates=people;candidateIndex=-1;photoIndex=0;
}
// Small, self-contained illustrations also work offline in the mobile WebView.
const inkArt=(body,view='0 0 64 64')=>`<svg aria-hidden="true" viewBox="${view}" fill="none" stroke="#263341" stroke-width="2.5" stroke-linejoin="round" stroke-linecap="round">${body}</svg>`;
const foodTiles=[
 ['Pizza','<path fill="#ffda83" d="M10 19Q30 1 55 15L34 57Z"/><path fill="#ed9046" d="M9 22Q3 19 9 13Q32 -2 56 11Q62 15 55 21Q33 9 9 22Z"/><g fill="#e9414f"><circle cx="25" cy="25" r="5"/><circle cx="41" cy="26" r="4"/><circle cx="33" cy="40" r="4"/></g>'],
 ['Strawberry','<path fill="#ff5365" d="M31 15C52 8 61 25 45 46Q32 67 19 47C3 26 9 10 31 15Z"/><path fill="#83bc77" d="M30 13Q17 5 14 9L23 17L16 23L30 20L37 27L39 19L51 18L40 12L46 5L33 10L29 4Z"/><path stroke="#fff0bd" d="M21 29l1 2m9-3v2m12-3-1 2m-15 9 1 2m9-3-1 2m-4 7v1"/>'],
 ['Coffee','<path fill="#fff9ef" d="M42 25C67 15 62 46 44 43L44 36Q59 33 45 30Z"/><ellipse cx="30" cy="51" rx="26" ry="6" fill="#ffbba9"/><path fill="#ffede0" d="M9 23H48Q50 52 28 52Q9 52 9 23Z"/><ellipse cx="28.5" cy="23" rx="19.5" ry="6" fill="#9c6142"/><path stroke="#fff4db" d="M18 24q8-5 20-1"/><path d="M23 13Q18 10 23 5m11 8q5-4 1-9M16 34q1 5 4 7"/>'],
 ['Gelato','<path fill="#ffcc80" d="M16 28L32 60L49 27Z"/><path stroke="#b97538" d="M26 40l8-8m-4 16 11-11m-15-4 10 10"/><path fill="#ffafbc" d="M14 24C10 0 50-4 50 24C60 34 43 38 38 31Q32 41 26 32C15 39 6 29 14 24Z"/><path stroke="#fff8ed" d="M21 17q2-5 8-6"/><path d="M34 19l2 2m5-6 1 2m-20 8 3-1"/>'],
 ['Croissant','<path fill="#efa34c" d="M6 47Q1 11 31 13Q60 11 58 47Q57 53 51 49Q32 27 13 49Q7 53 6 47Z"/><path fill="#ffca74" d="M10 25Q9 17 25 16L27 38L18 43ZM54 25Q55 17 39 16L37 38L46 43Z"/><path fill="#ffda8b" d="M20 15Q30 6 44 15L38 38Q31 35 26 38Z"/><path d="M9 34l5 1m41-1-5 1M27 18l4-1"/>'],
 ['Sushi','<rect x="8" y="22" width="48" height="29" rx="12" fill="#fffaf0"/><path fill="#ff8c6f" d="M5 28Q4 12 20 12H45Q59 12 59 28L57 32H7Z"/><path stroke="#fff5e6" d="M11 25l8-10m2 13 8-13m11 13 7-11m2 11 5-7"/><path fill="#426c5b" d="M27 12H38V51H27Z"/><path d="M15 39l2 1m26 4 2-2m3-5 1 1"/>'],
 ['Burger','<rect x="6" y="34" width="52" height="19" rx="9" fill="#ec9941"/><rect x="4" y="29" width="56" height="14" rx="7" fill="#965032"/><path fill="#ffdb56" d="M7 31H56L42 42 31 34H7Z"/><path fill="#86b355" d="M7 22H56Q65 34 49 31Q43 37 34 31Q26 36 18 31Q1 36 7 22Z"/><path fill="#ffbc58" d="M6 25Q6 7 32 7T58 25Z"/><path stroke="#fff5c7" d="M18 18l3-2m9-3h3m7 4 3 2"/>'],
 ['Watermelon','<path fill="#77b276" d="M3 24L58 12Q67 46 38 52Q10 58 3 24Z"/><path fill="#fff0ba" d="M4 24L58 12Q61 40 37 45Q15 50 4 24Z"/><path fill="#ff5b50" d="M5 24L57 13Q57 34 36 40Q16 44 5 24Z"/><path d="M21 28l2 2m9-4 1 3m11-6-1 3"/>'],
 ['Avocado','<path fill="#85ab55" d="M18 18Q22 4 32 4T46 18C49 28 57 32 55 42C53 65 10 65 9 42Q8 34 18 18Z"/><path fill="#d7ed82" d="M22 20Q32 -2 42 20C44 29 53 34 50 43C45 58 18 58 14 42Q13 35 22 20Z"/><circle fill="#aa6338" cx="32" cy="38" r="11"/><path stroke="#ffca89" d="M26 36l3-3"/>'],
 ['Pretzel','<path fill="none" stroke-width="13" d="M17 48C55 19 21 5 12 20C-5 48 50 65 54 32C56 5 14 12 46 48"/><path stroke="#d98934" stroke-width="8" d="M17 48C55 19 21 5 12 20C-5 48 50 65 54 32C56 5 14 12 46 48"/><path stroke="#fff2cc" d="M14 21l2-1m12 26 2 1m15-28 2 1m3 16-1 1"/>'],
 ['Fried egg','<path fill="#fffdf4" d="M6 31Q4 18 19 16C32 -3 60 10 54 29C70 48 46 61 30 53Q1 57 6 31Z"/><circle cx="31" cy="30" r="14" fill="#ffbc20"/><path stroke="#fff5cd" stroke-width="4" d="M23 28q1-5 7-6"/>'],
 ['Cherries','<path fill="#7cb474" d="M36 11Q26 1 10 10Q21 23 36 11Z"/><path d="M17 38Q31 28 38 6Q46 21 45 36"/><g fill="#d93045"><circle cx="18" cy="42" r="13"/><circle cx="45" cy="40" r="14"/></g><path stroke="#ffd7c9" stroke-width="4" d="M11 40l3-4m24 2 3-4"/>']
];
function quietArt(kind){
 const spark='<g stroke="#df1c3e" stroke-width="2.8"><path d="M31 52v14m-7-7h14M181 88v10m-5-5h10M166 24v12m-6-6h12"/><circle cx="55" cy="28" r="2"/><circle cx="192" cy="60" r="2"/></g>';
 const plate='<ellipse fill="#edf0f6" stroke="none" cx="110" cy="114" rx="71" ry="8"/>';
 const face='<g fill="#263341" stroke="none"><ellipse cx="98" cy="90" rx="2.4" ry="3.6"/><ellipse cx="122" cy="90" rx="2.4" ry="3.6"/></g><path d="M105 94q5 6 10 0"/><path stroke="#eba765" stroke-width="4" d="M88 95h4m36 0h4"/>';
 const bowl=`<path d="M72 54q-5-8 2-15t1-16m23 25q-6-8 2-16t1-15" stroke="#93aabc" stroke-width="3"/>
 <path fill="#ffcc77" d="M50 77q10-23 30-21 12-14 26-3 20-6 29 15Z"/>
 <path fill="#91bd75" d="M120 64q-1-27 24-32 3 25-24 32Zm6 3q15-23 37-15-7 19-37 15Z"/>
 <ellipse cx="105" cy="60" rx="21" ry="19" fill="#fffdf5"/><circle cx="106" cy="60" r="10" fill="#ffad24"/>
 <path fill="#fffbef" d="M54 74Q62 113 110 114Q158 113 166 74Z"/>
 <rect x="51" y="68" width="118" height="10" rx="5" fill="#e82847"/>${face}`;
 const note=`<g transform="rotate(-7 110 76)"><rect x="55" y="46" width="110" height="67" rx="9" fill="#e5ab4e"/><path fill="#cb8540" d="M56 53l49-34q5-4 10 0l49 34-54 43Z"/><rect x="70" y="29" width="80" height="66" rx="6" fill="#fffdf7"/><g transform="translate(83 32) scale(.85)">${foodTiles[1][1]}</g><path fill="#ffd17a" d="M55 53l55 39 55-39v51q0 9-9 9H64q-9 0-9-9Z"/><path fill="#ffe4ac" d="M58 109l47-30q5-3 10 0l47 30q-2 4-8 4H66q-6 0-8-4Z"/>${face}</g>`;
 const cup=`<path d="M56 64C26 54 34 94 57 88" stroke-width="10"/><path d="M56 64C26 54 34 94 57 88" stroke="#fffbef" stroke-width="5"/><path fill="#fffbef" d="M52 52h54v29Q106 108 79 108T52 81Z"/><ellipse cx="79" cy="52" rx="27" ry="7" fill="#b3734b"/><path stroke="#fff2cc" d="M65 52q10-5 25 0"/><path d="M73 74v3m18-3v3m-13 5q4 5 8 0" stroke-width="3.4"/><path stroke="#eba765" stroke-width="4" d="M66 82h4m24 0h4"/>`;
 const cups=`<g transform="rotate(10 79 80)">${cup}</g><g transform="translate(220 0) scale(-1 1) rotate(10 79 80)">${cup.replaceAll('#fffbef','#81a8bc')}</g><path stroke="#df1c3e" stroke-width="3.5" d="M110 32V17m-10 18-8-10m28 10 8-10"/>`;
 return inkArt(plate+spark+(kind==='discover'?bowl:kind==='likes'?note:cups),'0 0 220 132');
}
function quietPage(kind,filters=0){
 const discover=kind==='discover',likes=kind==='likes';
 const title=discover?'You’re all caught up':likes?'No new likes yet':'Your table for two';
 const copy=discover?(filters?'No more profiles match your filters.':'You’ve seen everyone nearby. Come back later to meet someone new.'):likes?'Share your Story on Instagram and invite friends to join FoodDate.':'No matches yet. When you both tap Date, your conversation starts here.';
 const action=discover?'refresh-passes':likes?'story':'nav';
 const label=discover?'Refresh profiles':likes?'Create Instagram Story':'Discover people';
 return `<div class="quiet-page"><section class="quiet-hero"><div class="quiet-art">${quietArt(kind)}</div>
 <h2>${title}</h2><p>${copy}</p>
 <button type="button" class="btn full" data-action="${action}" ${!likes&&!discover?'data-value="discover"':''}>${label}</button>
 ${discover&&filters?'<button class="btn secondary full" data-action="clear-location">Reset filters</button>':''}</section>
 ${discover?`<button class="pair-launch" data-action="play-pairs"><span class="tile-fan">${inkArt(foodTiles[0][1])}${inkArt(foodTiles[1][1])}</span><span><small>Mini game</small><strong>Snack Match</strong><span>Find six pairs in as few moves as you can.</span></span>${rowArrow}</button>`:''}
 </div>`;
}
let previousSnacks=[];
function shuffled(items){
 const deck=items.slice();
 for(let i=deck.length-1;i>0;i--){
  const j=Math.floor(Math.random()*(i+1));[deck[i],deck[j]]=[deck[j],deck[i]];
 }
 return deck;
}
function playPairs(){
 let moves=0,first=null,locked=false,found=0,best=0;
 try{best=Number(localStorage.getItem('fooddate.snack.best'))||0}catch{}
 const fresh=shuffled(foodTiles.filter(item=>!previousSnacks.includes(item))).slice(0,4);
 previousSnacks=fresh.concat(shuffled(foodTiles.filter(item=>!fresh.includes(item))).slice(0,2));
 const deck=shuffled([...previousSnacks,...previousSnacks]);
 let streak=0,peak=0;
 dialog(`<div class="snack-game"><div class="snack-head"><h2>Snack Match</h2><button type="button" class="close-icon" aria-label="Close game" data-action="close-dialog">${icon('x')}</button></div>
 <p>Find six pairs. Two in a row start a combo.</p><div class="snack-score" aria-live="polite"></div><div class="snack-combo" aria-live="polite"></div>
 <div class="snack-grid">${deck.map((d,i)=>`<button type="button" aria-label="Card ${i+1}" class="snack-tile"></button>`).join('')}</div>
 <button class="btn secondary full" type="button" data-redeal>Start over</button></div>`);
 const game=overlay.querySelector('.snack-game'),score=game.querySelector('.snack-score'),cards=[...game.querySelectorAll('.snack-tile')];
 const update=()=>{score.textContent=found===6?'All six pairs in '+moves+' moves!':found+'/6 pairs · '+moves+(moves===1?' move':' moves')+(best?' · Best '+best:'');
  const combo=game.querySelector('.snack-combo');
  combo.textContent=found===6?(peak>1?'Best combo ×'+peak:'Round complete'):streak>1?'Combo ×'+streak:streak?'Keep it going!':'';
 };
 update();
 game.querySelector('[data-redeal]').onclick=playPairs;
 function reveal(i,open){
  const card=cards[i];
  card.classList.toggle('open',open);
  card.setAttribute('aria-label','Card '+(i+1)+(open?', '+deck[i][0]:''));
  card.innerHTML=open?inkArt(deck[i][1]):'';
 }
 cards.forEach((card,i)=>card.onclick=()=>{
  if(locked||card.disabled||i===first)return;
  reveal(i,true);
  if(first===null){first=i;return}
  const other=first;first=null;moves++;
  if(deck[other]===deck[i]){
   found++;streak++;peak=Math.max(peak,streak);
   for(const k of [other,i]){cards[k].disabled=true;cards[k].classList.add('paired')}
   if(found===6){
    if(!best||moves<best){try{localStorage.setItem('fooddate.snack.best',String(moves))}catch{}}
    const again=game.querySelector('[data-redeal]');
    again.textContent='Play again';again.classList.remove('secondary');again.focus();
   }
  }else{
   streak=0;locked=true;
   setTimeout(()=>{if(game.isConnected){reveal(other,false);reveal(i,false);locked=false}},700);
  }
  update();
 });
}
function likesPanel(){
 const paid=hasPlus()&&likesExpiry>Date.now();
 const offer=paid?'':`<button type="button" class="plus-link" data-action="premium">
 <span><strong>FoodDate<span>+</span></strong><small>See who liked you and send unlimited likes.</small></span>${rowArrow}</button>`;
 if(!incomingTotal)return `<div class="empty-likes">${offer}${quietPage('likes')}</div>`;
 if(paid)return `<ul class="liked-grid">${candidates.map((p,i)=>{
  const photo=imgURL(p.photos?.[0]);
  return `<li><button class="liked-person" data-action="open-like" data-value="${i}">
   <span class="liked-initial" aria-hidden="true">${E(p.name?.[0]||'')}</span>
   ${photo?`<img src="${photo}" alt="" loading="${i<6?'eager':'lazy'}" onerror="this.remove()">`:''}
   <span class="liked-caption"><strong>${E(p.name)}, ${E(p.age)}</strong>${p.city?`<small>${E(p.city)}</small>`:''}</span>
  </button></li>`;
 }).join('')}</ul>`;
 const rows=Array.from({length:Math.min(incomingTotal,likesShown)},(_,i)=>
  `<li><button class="liked-person locked" data-action="premium" aria-label="Hidden profile ${i+1}. View FoodDate+">
   <span class="blur-face" aria-hidden="true" style="--col:${i%3*50}%;--row:${i%4*100/3}%"></span>
   <span class="liked-lock" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9"><rect x="5" y="10" width="14" height="11" rx="3"/><path d="M8 10V7a4 4 0 0 1 8 0v3"/></svg></span>
   <span class="liked-caption" aria-hidden="true"><span class="blur-lines" style="--name:${62+i%4*7}%"></span></span>
  </button></li>`).join('');
 return offer+`<ul class="liked-grid">${rows}</ul>`+(incomingTotal>likesShown?'<button class="btn secondary full" data-action="more-likes">Show more</button>':'');
}
let likesShown=20;
// Retain decoded images for a bounded window, never the entire feed.
const warmPhotos=new Map();
function warmProfiles(){
 const paths=[...(profile?.photos||[]),...candidates.slice(candidateIndex,candidateIndex+4).flatMap((p,i)=>p.photos?.slice(0,i<2?3:1)||[])];
 const urls=paths.map(path=>photoLinks.get(path)?.url).filter(Boolean);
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
function renderDiscover(keepHeading=false){const likes=page==='likes',count=activeFilters(discoverFilters()),ready=profile?.moderation_status==='approved',p=ready?candidates[candidateIndex]:null;const html=`${top()}<main class="app discover-page ${p?'has-candidate':''}">${likes?`<div class="app-heading likes-heading">${p?'<button class="thread-back" data-action="back-likes" aria-label="Back to Likes">'+rowArrow+'</button>':''}<h1>Likes you</h1><span class="likes-count">${incomingTotal}</span></div>`:''}<div class="discover-layout"><section>${!ready?'<section class="status-panel"><h2>Account suspended</h2></section>':likes&&!p?likesPanel():p?personCard(p)+`<div class="swipe-actions"><button class="btn secondary" data-action="swipe" data-value="no" aria-label="Pass" title="Pass">${icon('x')}</button><button class="btn" data-action="swipe" data-value="yes"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 20.5 3.7 12.3a5.25 5.25 0 0 1 7.43-7.43L12 5.74l.87-.87a5.25 5.25 0 0 1 7.43 7.43Z"/></svg> Date</button></div>`:quietPage('discover',count)}</section></div></main>`;
 const main=keepHeading&&root.querySelector('.discover-page');
 if(main){
  const template=document.createElement('template');template.innerHTML=html;
  main.classList.toggle('has-candidate',!!p);
  main.querySelector('.discover-layout').replaceWith(template.content.querySelector('.discover-layout'));
 }else root.innerHTML=html;
 if(p)bindGallery();
 if(!likes&&p)warmProfiles();
}
const pinKey=()=> 'fooddate.pin.'+user.id;
function pinnedChats(){
 if(review)return review.pins;
 try{
  const raw=localStorage.getItem(pinKey());
  if(!raw)return new Set();
  return new Set(raw.startsWith('[')?JSON.parse(raw):[raw]);
 }catch{return new Set()}
}
function togglePin(){
 if(!currentMatch||!user)return;
 const pins=pinnedChats(),unpin=pins.delete(currentMatch);
 if(!unpin)pins.add(currentMatch);
 if(review)saveReviewTab();
 else try{localStorage.setItem(pinKey(),JSON.stringify([...pins]))}
 catch{toast('This browser can’t save pins.');return}
 closeDialog();toast(unpin?'Chat unpinned.':'Chat pinned to the top.');
}
function matchSignals(id){
 const upcoming=plannedDates?.filter(d=>d.match_id===id&&Date.parse(d.meeting_at)>Date.now())||[];
 const confirmed=upcoming.some(d=>d.status==='accepted');
 const invite=upcoming.find(d=>d.status==='pending');
 if(!confirmed&&!invite)return '';
 const [kind,label]=confirmed?['confirmed','Date confirmed']:invite.proposer===user.id?['sent','Invite sent']:['incoming','Invite received'];
 return '<span class="date-signal '+kind+'">'+label+'</span>';
}
const chatDrafts=new Map();
let matchQuery='',inboxScroll=0,likesScroll=0;
function resetViewState(){chatDrafts.clear();matchQuery='';inboxScroll=likesScroll=0}
function filterInbox(){
 const search=root.querySelector('#match-search');
 if(!search)return;
 const normalize=s=>s.normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase().trim();
 const q=normalize(matchQuery);
 let count=0;
 for(const row of root.querySelectorAll('.conversation-list .match-row')){
  row.hidden=!normalize(row.querySelector('.meta strong').textContent).includes(q);
  if(!row.hidden)count++;
 }
 root.querySelector('.empty-search').hidden=!!count;
}
function renderMatches(){
 const m=matches.find(x=>x.id===currentMatch);
 if(m){renderConversation(m);return}
 currentMatch=null;
 const realCount=matches.length,pins=pinnedChats();
 const searching=document.activeElement?.id==='match-search',pos=searching?document.activeElement.selectionStart:0;
 if(realCount<5)matchQuery='';
 // my_matches already returns most recent activity first. Preserve that order within each group.
 const ordered=[...matches].sort((a,b)=>Number(pins.has(b.id))-Number(pins.has(a.id)));
 root.innerHTML=`${top()}<main class="app inbox"><div class="app-heading likes-heading"><h1>Matches</h1><span class="likes-count">${realCount}</span></div>
 ${datesList()}${matches.length?`${realCount>=5?`<label class="match-search">${icon('discover')}<input id="match-search" type="search" autocomplete="off" aria-label="Search matches" placeholder="Search matches" value="${E(matchQuery)}"></label><p class="empty-search muted" role="status" hidden>No matches with that name.</p>`:''}<section class="conversation-list" aria-label="Conversations">${plannedDates?.some(d=>d.status==='accepted'&&Date.parse(d.meeting_at)>Date.now()&&matches.some(m=>m.id===d.match_id))?'<h2>Conversations</h2>':''}
 ${ordered.map(x=>`<div class="match-row"><button class="avatar-link" aria-label="View ${E(x.person.name)}’s profile" data-action="match-profile" data-value="${E(x.id)}"><span class="match-portrait">${avatar(x.person)}${pins.has(x.id)?'<span class="chat-pin" role="img" aria-label="Pinned"><svg viewBox="0 0 24 24"><path d="M6 3h12M8 3v7l-4 5h16l-4-5V3M12 15v7"/></svg></span>':''}</span></button><button class="chat-link" data-action="open-match" data-value="${E(x.id)}">
 <span class="meta"><strong>${E(x.person.name)}</strong><span class="snippet">${chatDrafts.has(x.id)?'<span class="draft-marker">Draft · </span>'+E(chatDrafts.get(x.id)):E(x.last||'Say hello to '+x.person.name)}</span>${matchSignals(x.id)}</span>${rowArrow}</button></div>`).join('')}</section>`:
 quietPage('matches')}</main>`;
 const search=root.querySelector('#match-search');
 if(search){
  search.oninput=()=>{matchQuery=search.value;filterInbox()};filterInbox();
  if(searching){search.focus({preventScroll:true});search.setSelectionRange(pos,pos)}
 }
}
function renderConversation(m){
 const p=m.person;
 root.innerHTML=`<main class="conversation" aria-label="Conversation with ${E(p.name)}">
 <header class="conversation-head">
 <button type="button" class="thread-back" data-action="close-chat" aria-label="Back to matches">${rowArrow}</button>
 <button type="button" class="thread-person" data-action="view-match" aria-label="View ${E(p.name)}’s profile">
 ${avatar(p)}<span class="thread-name"><strong>${E(p.name)}</strong></span></button>
 <button type="button" class="thread-menu" data-action="safety" aria-label="Conversation options" aria-haspopup="dialog">${moreIcon}</button>
 </header>
 <div class="thread-planner">
 <button type="button" data-action="propose-meetup"><svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="5" width="18" height="16" rx="3"/><path d="M7 3v4m10-4v4M3 10h18m-9 3v5m-2.5-2.5h5"/></svg><span>Plan a date</span></button>
 <button type="button" class="games-button" data-action="play-pairs"><svg viewBox="0 0 24 24" aria-hidden="true"><rect x="8" y="5" width="12" height="16" rx="2"/><path d="M5 17H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9"/><path d="m14 10 2 3-2 3-2-3Z"/></svg><span>Snack Match</span></button>
 <button type="button" class="date-summary" data-action="jump-date" hidden></button>
 ${presence(p)}
 </div>
 <section class="chat-body" id="chat-body" role="log" aria-label="Messages"></section>
 <form class="chat-form" id="chat-form" data-chat="${E(m.id)}">
 <input class="input" name="message" placeholder="Write a message…" maxlength="2000" required autocomplete="off" aria-label="Message">
 <button class="btn" type="submit" aria-label="Send message"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 20V4M5 11l7-7 7 7"/></svg></button>
 </form></main>`;
 const composer=root.querySelector('#chat-form input');
 composer.value=chatDrafts.get(m.id)||'';
 composer.oninput=()=>{if(composer.value.trim())chatDrafts.set(m.id,composer.value);else chatDrafts.delete(m.id)};
 renderMessages(true);
}
function viewMatchProfile(id=currentMatch){
 const person=matches.find(x=>x.id===id)?.person;
 if(!person)return;
 photoIndex=0;
 dialog(`<main class="app discover-page own-preview match-profile">
 <div class="match-profile-top"><button type="button" data-action="close-dialog" class="thread-back" aria-label="${currentMatch?'Back to conversation':'Back to matches'}" >${rowArrow}</button><strong>Profile</strong></div>
 ${personCard(person,true)}
 </main>`);
 bindGallery();
}
function meetupStatus(m){return m.status==='pending'&&new Date(m.meeting_at).getTime()<=Date.now()?'expired':m.status}
function invitationBill(m,mine){
 if(typeof m.inviter_pays!=='boolean')return '';
 const label=m.inviter_pays?(mine?'You offered to pay':'Your date offered to pay'):(mine?'You asked your date to pay':'Your date asks you to pay');
 return `<div><small>Who pays?</small><strong>${label}</strong></div>`;
}
function meetupCard(m){const mine=m.proposer===user.id, status=meetupStatus(m), labels={pending:'Awaiting acceptance',accepted:'Accepted',declined:'Declined',cancelled:'Cancelled',expired:'Expired'}, date=new Date(m.meeting_at).toLocaleString([], {weekday:'short',day:'numeric',month:'short',year:'numeric',hour:'2-digit',minute:'2-digit',timeZoneName:'short'});let actions='';const action=(label,v,primary=false)=>`<button class="btn ${primary?'':'secondary'}" data-action="meetup-response" data-value="${E(v)}" data-id="${E(m.id)}">${label}</button>`;if(status==='pending'){actions=mine?action('Withdraw invitation','cancelled'):action('Decline','declined')+action('Accept date','accepted',true);}else if(status==='accepted'&&new Date(m.meeting_at).getTime()>Date.now())actions=action('Cancel date','cancelled');return `<article id="invitation-${E(m.id)}" class="meetup-card ${mine?'mine':''}"><div class="meetup-card-head"><span>${icon('pin')} Date invitation</span><span class="meetup-state ${E(status)}">${labels[status]||'Unknown'}</span></div><div class="meetup-details"><div><small>Meetup place</small><strong>${E(m.meeting_place)}</strong></div><div><small>Date & time · your local time</small><strong>${E(date)}</strong></div>${invitationBill(m,mine)}${m.restaurant?`<div><small>Restaurant afterwards</small><strong>${E(m.restaurant)}</strong></div>`:''}<p>${status==='pending'?(mine?'Waiting for your date to accept.':'Accept to confirm your meetup together.'):status==='accepted'?'You both agreed to meet.':status==='expired'?'The proposed time has passed.':'This meetup is no longer planned.'}</p></div>${''}${actions?`<div class="meetup-actions">${actions}</div>`:''}<time>${E(new Date(m.created_at).toLocaleTimeString([],{hour:'2-digit',minute:'2-digit'}))}</time></article>`}
function pinnedDate(){
 return meetups.find(m=>m.match_id===currentMatch&&['pending','accepted'].includes(m.status)&&Date.parse(m.meeting_at)>Date.now());
}
function jumpToDate(){
 const m=pinnedDate();
 if(m)document.getElementById('invitation-'+m.id)?.scrollIntoView({block:'center',behavior:reduceMotion()?'instant':'smooth'});
 else updateDateSummary();
}
function updateDateSummary(){
 const summary=root.querySelector('.thread-planner .date-summary');
 if(!summary)return;
 const m=pinnedDate(),label=root.querySelector('.thread-planner [data-action=propose-meetup] span');
 const key=m?JSON.stringify(m):'none';
 if(summary.dataset.key===key)return;
 summary.dataset.key=key;
 summary.hidden=!m;
 label.textContent=m?'View date':'Plan a date';
 if(!m){summary.textContent='';return}
 const status=m.status==='accepted'?'Date confirmed':m.proposer===user.id?'Awaiting reply':'New invitation';
 const when=new Date(m.meeting_at).toLocaleString([],{weekday:'short',day:'numeric',month:'short',hour:'2-digit',minute:'2-digit'});
 summary.innerHTML=`<strong>${status} · ${E(when)}</strong><small>${E(m.meeting_place)}</small>`;
}
function chatWelcome(){
 const person=matches.find(m=>m.id===currentMatch)?.person;
 if(!person)return '';
 return `<div class="starter"><div class="intro-pair" aria-hidden="true">${avatar(profile)}${avatar(person)}</div>
 <strong>Say hi to ${E(person.name)}</strong>
 <div class="prompts">${['What’s your go-to dinner spot?', 'Coffee or a late-night pizza?'].map(t=>`<button type="button" data-action="starter">${t}</button>`).join('')}</div></div>`;
}
function dayStamp(item,previous){
 const date=new Date(item.created_at);
 if(!Number.isFinite(date.getTime())||date.toDateString()===new Date(previous?.created_at).toDateString())return '';
 const today=new Date(),yesterday=new Date();yesterday.setDate(today.getDate()-1);
 const label=date.toDateString()===today.toDateString()?'Today':date.toDateString()===yesterday.toDateString()?'Yesterday':date.toLocaleDateString('en-GB',{day:'numeric',month:'short',year:date.getFullYear()===today.getFullYear()?undefined:'numeric'});
 return '<div class="chat-day">'+E(label)+'</div>';
}
function renderMessages(force=false){const el=document.getElementById('chat-body');if(!el)return;updateDateSummary();const previous=el.scrollTop,bottom=el.scrollHeight-previous-el.clientHeight<=2;const items=[...messages.map(x=>({...x,kind:'message'})),...meetups.filter(m=>m.match_id===currentMatch).map(x=>({...x,kind:'meetup'}))].sort((a,b)=>new Date(a.created_at)-new Date(b.created_at));const html=items.length?items.map((x,i)=>dayStamp(x,items[i-1])+(x.kind==='meetup'?meetupCard(x):`<div class="bubble ${x.sender===user.id?'mine':''}">${E(x.body)}<time>${E(new Date(x.created_at).toLocaleTimeString([],{hour:'2-digit',minute:'2-digit'}))}</time></div>`)).join(''):chatWelcome();const changed=el.renderedMessages!==html;
 if(changed){el.renderedMessages=html;el.innerHTML=html}
 if(force||(changed&&bottom))el.scrollTop=items.length?el.scrollHeight:0;
 else if(changed)el.scrollTop=Math.max(0,previous)}
function proposeMeetup(){
 if(!currentMatch)return;
 const localDay=offset=>{
  const d=new Date();d.setDate(d.getDate()+offset);
  return [d.getFullYear(),String(d.getMonth()+1).padStart(2,'0'),String(d.getDate()).padStart(2,'0')].join('-');
 };
 const day=localDay(0),tomorrow=localDay(1);
 function picker(type,title,options){
  return `<div class="field quick-plan"><label for="meeting-${type}">${title}</label><div class="plan-picks">
   ${options.map(([v,label])=>`<button type="button" aria-pressed="false" data-pick="${v}">${label}</button>`).join('')}
   <div class="custom-plan"><span aria-hidden="true">${type==='date'?'Pick date':'Pick time'}</span><input id="meeting-${type}" name="${type}" type="${type}" ${type==='date'?'min="'+day+'"':''} required></div>
  </div></div>`;
 }
 dialog(`<h2>Send date invitation</h2><p>Suggest a time and a public meeting point for ${E(targetPerson().name)}.</p><form id="meetup-form" class="meetup-form" data-match="${E(currentMatch)}"><div class="field"><label for="meeting-place">Meetup place</label><input id="meeting-place" name="place" placeholder="Main station, outside the entrance" required maxlength="250"></div>${picker('date','Date',[[day,'Today'],[tomorrow,'Tomorrow']])}${picker('time','Time',[['12:30','12:30'],['19:00','19:00']])}<div class="field"><label for="restaurant">Restaurant afterwards (optional)</label><input id="restaurant" name="restaurant" maxlength="250" placeholder="Restaurant name or address"></div><fieldset class="filter-group bill-choice"><legend>Who pays?</legend><div>
<label><input type="radio" name="payer" value="me" required><span>I’ll pay</span></label>
<label><input type="radio" name="payer" value="date" required><span>I’d like my date to pay</span></label></div>
</fieldset><div class="meetup-form-note">Times use your local time zone. Your date is confirmed when both of you agree.</div><button type="submit" class="btn full">Send date invitation</button><button type="button" class="btn secondary full" data-action="close-dialog">Cancel</button></form>`);
 const form=overlay.querySelector('#meetup-form'),date=form.elements.namedItem('date'),time=form.elements.namedItem('time');
 const past=t=>date.value&&t&&new Date(date.value+'T'+t).getTime()<=Date.now();
 function sync(){
  if(past(time.value))time.value='';
  for(const field of [date,time]){
   const group=field.closest('.plan-picks');
   let preset=false;
   group.querySelectorAll('[data-pick]').forEach(btn=>{
    const active=field.value===btn.dataset.pick;
    btn.disabled=field===time&&!!past(btn.dataset.pick);
    btn.setAttribute('aria-pressed',String(active));preset=preset||active;
   });
   const custom=field.value&&!preset;
   field.parentElement.classList.toggle('chosen',!!custom);
   field.previousElementSibling.textContent=custom?(field===date?new Date(field.value+'T12:00').toLocaleDateString('en-GB',{day:'numeric',month:'short',year:'2-digit'}):field.value):(field===date?'Pick date':'Pick time');
  }
 }
 form.querySelectorAll('[data-pick]').forEach(btn=>btn.onclick=()=>{
  btn.closest('.plan-picks').querySelector('input').value=btn.dataset.pick;sync();
 });
 for(const field of [date,time]){
  field.onchange=sync;
  field.onclick=()=>{try{field.showPicker?.()}catch{}};
 }
 sync();
}
async function submitMeetup(form){const f=new FormData(form),id=form.dataset.match;if(!id||id!==currentMatch)throw Error('Open the conversation again.');const payer=f.get('payer');
 if(!['me','date'].includes(payer))throw Error('Choose who pays.');
 const paying=payer==='me';
 const place=String(f.get('place')).trim(),restaurant=String(f.get('restaurant')).trim(),date=new Date(`${f.get('date')}T${f.get('time')}`);if(!place||!Number.isFinite(date.getTime())||date.getTime()<=Date.now())throw Error('Choose a meeting place and a future date and time.');if(restaurant&&restaurant.toLowerCase()===place.toLowerCase())throw Error('Choose a meeting point separate from the restaurant.');await rpc('send_date_invitation',{match_key:id,place,paying,meeting_time:date.toISOString(),restaurant_name:restaurant||null});closeDialog();await Promise.all([loadMessages(id),loadMatches()]);renderMessages(true);toast('Date invitation sent.')}
async function respondMeetup(id,status){const matchId=currentMatch,m=meetups.find(x=>x.id===id&&x.match_id===matchId);if(!m)return;
 await rpc('respond_meetup',{meetup_key:id,new_status:status});refreshAlerts();await Promise.all([loadMessages(matchId),loadMatches()]);toast(status==='accepted'?'Meetup accepted.':status==='declined'?'Meetup declined.':'Meetup cancelled.')}

function render(){if(!user&&signupOpen)renderSetup();else if(!user)renderAuth();else if(!profile||editing)renderSetup();else if(page==='profile')renderOwnProfile();else if(page==='settings')renderSettings();else if(page==='feedback')renderFeedback();else if(page==='discover')renderDiscover();else if(page==='matches')renderMatches();else renderDiscover()}
function rememberPending(email){try{sessionStorage.setItem('fooddate.pending-signup',JSON.stringify({email,draft,createdAt:Date.now()}));return true}catch{return false}}
function pendingFor(email){try{const p=JSON.parse(sessionStorage.getItem('fooddate.pending-signup')||'null');if(p&&Date.now()-p.createdAt>86400000){clearPending();return null}return p&&p.email===String(email||'').toLowerCase()?p.draft:null}catch{return null}}
function clearPending(){try{sessionStorage.removeItem('fooddate.pending-signup')}catch{}}
function startSignup(){const entered=root.querySelector('#email')?.value.trim()||'';signupOpen=true;credentials={email:entered,password:'',consent:false};draft=blank();editing=false;renderSetup();window.scrollTo(0,0)}
async function loadProfile(){clearTabs();{const {data,error:e}=await db.from('profiles').select('*').eq('id',user.id).maybeSingle();if(e)throw e;profile=data||null}draft=profile?structuredClone(profile):pendingFor(user.email)||blank();step=0;editing=false;signupOpen=false;page='discover';if(profile){syncDevice("refresh").catch(()=>{});if(pendingFor(user.email))clearPending();await loadCandidates()}else if(pendingFor(user.email)){try{await saveProfile();return}catch(e){renderSetup();error('Account verified. Finish saving your profile: '+e.message);return}}render()}
// A local, disposable store-review session. No Supabase identity, mail, messages or purchases.
const reviewerEmail='review@fooddate.example';
let review=null;
const reviewKey='fooddate.reviewer.v1';
function saveReviewTab(){
 if(!review||user?.email!==reviewerEmail)return;
 const {threads,plans,blocked,seen,passed,plus,used}=review;
 const snapshot={id:user.id,profile,threads,plans,pins:[...review.pins],blocked:[...blocked],seen:[...seen],passed:[...passed],plus,used};
 try{sessionStorage.setItem(reviewKey,JSON.stringify(snapshot))}
 catch{try{sessionStorage.setItem(reviewKey,JSON.stringify({id:user.id}))}catch{}}
}
function reviewTab(){
 try{
  const saved=JSON.parse(sessionStorage.getItem(reviewKey));
  if(/^review-[a-f0-9-]{36}$/.test(saved?.id))return saved;
 }catch{}
 return null;
}
window.addEventListener('pagehide',saveReviewTab);
document.addEventListener('visibilitychange',()=>{if(document.hidden)saveReviewTab()});
async function startReview(password){
 const digest=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(password));
 if(Array.from(new Uint8Array(digest),b=>b.toString(16).padStart(2,'0')).join('')!=='9561eeaa5c9389a7f28a2cde5109a7e99007b8087a08e1ac21a83c8604b534ed')throw Error('Incorrect email or password.');
 return openReviewTab(null);
}
async function openReviewTab(saved){resetViewState();clearTabs();
 if(user||review)return;
 const account={id:saved?.id||'review-'+crypto.randomUUID(),email:reviewerEmail};
 const photos=[0,1,2].map(i=>{
  const key='review-photo-'+i;
  photoLinks.set(key,{url:'https://fooddate.app/samples/portraits/11-'+i+'.jpg',until:Infinity});return key;
 });
 const me={id:account.id,name:'Alex',birthdate:'1997-04-16',gender:'other',want:'all',city:'Zürich',country:'Switzerland',pay:'any',photos,likes:['Dim sum, gelato and strong coffee'],dislikes:['Liquorice'],moderation_status:'approved'};
 const people=swissCards(me,filterDefaults).sort((a,b)=>Number(a.id.slice(7))-Number(b.id.slice(7)));
 const state={me,people,threads:[],plans:[],blocked:new Set(),seen:new Set(),passed:new Set(),likes:new Set(people.slice(7,10).map(p=>p.id)),plus:false,used:0};
 const at=minutes=>new Date(Date.now()+minutes*60000).toISOString();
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
 thread(people[5],['I have to work late, sorry!','>No worries. Let’s find another evening.'],360);
 thread(people[6],['>Did you ever try that ramen place?','Yes! The mushroom broth was incredible.'],3000);
 plan(0,'pending',26,'Opera House entrance','Pasta by the Lake',false,true);
 plan(1,'accepted',18,'Zug boat pier','Lakeside Café',true,true);
 plan(2,'pending',52,'Winterthur station clock','Sunday Brunch',true,false);
 plan(4,'declined',72,'Market square','',true,true);
 plan(5,'cancelled',32,'Chapel Bridge','',false,false);
 plan(6,'pending',-24,'Basel station','Ramen Bar',false,true);
 state.pins=new Set(['chat-sample-3']); // Elin
 state.addThread=thread;
 state.available=p=>!state.seen.has(p.id)&&!state.passed.has(p.id)&&!state.blocked.has(p.id);
 state.send=({match_id,body})=>{
  const t=state.threads.find(t=>t.id===match_id);
  if(!t)throw Error('Conversation unavailable.');
  t.rows.push({id:crypto.randomUUID(),match_id,sender:me.id,body,created_at:at(0)});t.updated=Date.now();
 };
 state.action=(name,a={})=>{
  switch(name){
   case 'like_status':return {free:5,daily:5,used:state.used,expires:state.plus?at(43200):null,reset:at(1440),premium:0,cents:490,days:30};
   case 'my_alerts':case 'touch_presence':return [];
   case 'incoming_likes':{
    const people=state.people.filter(p=>state.available(p)&&state.likes.has(p.id));
    return {total:people.length,people};
   }
   case 'reset_discovery_passes':state.passed.clear();return;
   case 'web_swipe':{
    const p=people.find(p=>p.id===a.target);
    if(!p||!state.available(p))throw Error('Profile unavailable.');
    if(!a.decision){state.passed.add(p.id);return null}
    state.seen.add(p.id);
    if(!state.plus)state.used++;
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
   case 'remove_match':state.threads=state.threads.filter(t=>t.id!==a.match_to_remove);break;
   case 'report_person':return;
   default:throw Error('Unavailable in this fictional session.');
  }
  state.plans=state.plans.filter(d=>state.threads.some(t=>t.id===d.match_id));
 };
 if(saved?.profile?.id===account.id&&Array.isArray(saved.threads)&&Array.isArray(saved.plans)){
  state.me=saved.profile;
  const roster=new Set(people.map(p=>p.id));
  state.threads=saved.threads.filter(t=>roster.has(t.person?.id));
  const activeChats=new Set(state.threads.map(t=>t.id));
  state.plans=saved.plans.filter(d=>activeChats.has(d.match_id));
  for(const key of ['blocked','seen','passed'])state[key]=new Set((Array.isArray(saved[key])?saved[key]:[]).filter(id=>roster.has(id)));
  if(Array.isArray(saved.pins))state.pins=new Set(saved.pins.filter(id=>activeChats.has(id)));
  state.plus=!!saved.plus;state.used=Number(saved.used)||0;
 }
 review=state;user=account;profile=state.me;draft=structuredClone(profile);saveReviewTab();editing=false;signupOpen=false;page='discover';checkoutReady=false;likesShown=20;
 await loadCandidates();render();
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
   photoLinks.set(key,{url:'https://fooddate.app/samples/portraits/'+i+'-'+j+'.jpg',until:Infinity});
   return key;
  });
  return {...p,photos,fictional:true};
 }).filter(p=>(profile.want==='all'||profile.want===p.gender)&&p.age>=(f.min_age??18)&&p.age<=(f.max_age??100)
   &&(!f.radius_km||distance(origin,p.city)<=Math.sin(f.radius_km/12742)**2))
 .sort((a,b)=>distance(origin,a.city)-distance(origin,b.city));
}
async function loadCandidates(){const request=++viewRequest;await fetchQuota();if(!user||request!==viewRequest)return;{const member=user.id;
 const {data:status,error:statusError}=review?{data:profile}:await db.from('profiles').select('moderation_status').eq('id',member).maybeSingle();
 if(statusError)throw statusError;
 if(request!==viewRequest||member!==user?.id||!profile)return;
 profile.moderation_status=status?.moderation_status||'rejected';
 candidates=[];
 if(profile.moderation_status==='approved'){
  heartbeat();refreshAlerts();if(!nativeApp&&!checkoutReady&&!hasPlus())void checkCheckout().catch(()=>{});
  const filters=discoverFilters();
  const {data,error:e}=review?{data:swissCards(profile,filters).filter(review.available)}:await db.rpc('discover_nearby',{...filters,recent:'any'});
  if(e)throw e;
  if(request!==viewRequest||member!==user?.id)return;candidates=(data||[]).filter(p=>p.country===profile.country);
 }await preparePhotos([profile,...candidates]);if(request!==viewRequest||member!==user?.id)return}candidateIndex=0;photoIndex=0}
async function saveProfile(){clearTabs();if(draft.photos.length!==3)throw Error('Add all 3 profile photos.');const photos=[...draft.photos];for(let i=0;i<photos.length;i++){if(!review&&photos[i].startsWith('data:image/')){const blob=await (await fetch(photos[i])).blob();photos[i]=await storePhoto(blob)}}const row={id:user.id,name:draft.name.trim(),birthdate:draft.birthdate,gender:draft.gender,want:draft.want,country:draft.country.trim(),city:draft.city.trim(),likes:[draft.likes.join(', ').trim()],dislikes:(draft.dislikes||[]).join(', ').trim()?[(draft.dislikes||[]).join(', ').trim()]:[],pay:draft.pay,photos};if(review)review.me=row;else{const {error:e}=await db.from('profiles').upsert(row);if(e)throw e}profile={...row,moderation_status:'approved'};const wasEditing=editing;editing=false;signupOpen=false;credentials={email:'',password:'',consent:false};if(pendingFor(user.email))clearPending();if(wasEditing){await navigate('profile');return}page='discover';await loadCandidates();render()}
async function loadMatches(){
 const owner=user.id,request=++matchRequest;

 const [{data,error},dates]=review?
  [{data:[...review.threads].sort((a,b)=>b.updated-a.updated).map(t=>({id:t.id,person:t.person,last_message:t.rows.at(-1)?.body}))},await upcomingDates()]:
  await Promise.all([db.rpc('my_matches'),upcomingDates().catch(()=>null)]);
 if(owner!==user?.id||request!==matchRequest)return;
 if(error)throw error;
 for(const id of chatDrafts.keys())if(!data?.some(m=>m.id===id))chatDrafts.delete(id);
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
function stopPoll(){clearInterval(poll);poll=null;generation++}
function startPoll(){stopPoll();poll=setInterval(async()=>{if(page!=='matches'||!user)return;try{const before=JSON.stringify([matches,plannedDates]);await loadMatches();if(page!=='matches'||!user)return;if(currentMatch&&!matches.some(m=>m.id===currentMatch)){closeDialog();currentMatch=null;messages=[];renderMatches();toast('This match is no longer available.');return}if(!currentMatch&&before!==JSON.stringify([matches,plannedDates]))renderMatches();if(currentMatch)await loadMessages(currentMatch)}catch(e){console.warn(e.message)}},3500)}
const tabState=new Map();
let navSequence=0;
function clearTabs(){tabState.clear();navSequence++}
function rememberTab(){
 if(!user||!['discover','likes','matches'].includes(page)||root.querySelector('main[aria-busy=true]')||!root.querySelector('.discover-layout,.inbox'))return;
 const now=Date.now(),stamp=tabState.get(page)?.stamp||now;
 tabState.set(page,{owner:user.id,stamp,people:candidates,index:candidateIndex,total:incomingTotal,expiry:likesExpiry,filters:JSON.stringify(discoverFilters())});
}
async function navigate(p,fromTab=false){
 const button=root.querySelector('.nav [data-value="'+p+'"]');
 if(fromTab&&button&&page===p&&!currentMatch&&root.querySelector('.inbox,.profile-tab,.discover-layout')&&!root.querySelector('main[aria-busy=true]')&&!(p==='likes'&&candidateIndex>=0)){
  window.scrollTo({top:0,behavior:reduceMotion()?'instant':'smooth'});return;
 }
 const timer=setTimeout(()=>{if(button?.isConnected)button.setAttribute('data-waiting','')},140);
 try{await loadTab(p)}finally{clearTimeout(timer);button?.removeAttribute('data-waiting')}
}
async function loadTab(p){
 storyRequest++;
 rememberTab();
 const seq=++navSequence,owner=user.id;
 viewRequest++;stopPoll();page=p;candidates=[];likesExpiry=0;incomingTotal=0;photoIndex=0;currentMatch=null;messages=[];
 const cached=tabState.get(p);
 const recent=cached&&cached.owner===owner&&Date.now()-cached.stamp<30000&&cached.filters===JSON.stringify(discoverFilters());
 const current=()=>seq===navSequence&&page===p&&user?.id===owner;

 if(recent&&(p==='discover'||(p==='likes'&&(!cached.expiry||cached.expiry>Date.now())&&hasPlus()===!!cached.expiry))){
  candidates=cached.people;candidateIndex=p==='likes'?-1:cached.index;incomingTotal=cached.total;likesExpiry=cached.expiry;
  renderDiscover();window.scrollTo(0,0);return;
 }
 // Never clear the current page for an intermediate loading frame.
 const previous=root.querySelector('main');
 if(previous){previous.inert=true;previous.setAttribute('aria-busy','true')}
 const actions=root.querySelector('.header-actions');
 if(actions)actions.inert=true;
 if(p==='profile'){
  await preparePhotos([profile]).catch(()=>{});
  if(current())renderOwnProfile();
  return;
 }
 const reuse=p==='matches'&&recent;
 const prior=reuse?JSON.stringify([matches,plannedDates]):null;
 if(reuse){renderMatches();window.scrollTo(0,0)}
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
 if(reuse&&prior===JSON.stringify([matches,plannedDates]))return;
 render();window.scrollTo(0,0);
}
function haptic(kind){
 try{
  if(nativeApp)window.flutter_inappwebview?.callHandler('fooddateHaptic',kind)?.catch(()=>{});
  else navigator.vibrate?.({threshold:8,pass:14,date:22}[kind]);
 }catch{}
}
const reduceMotion=()=>window.matchMedia?.('(prefers-reduced-motion: reduce)')?.matches;
let afterMatch=null;
async function advanceProfile(card,member){
  tabState.delete('matches');tabState.delete(page==='likes'?'discover':'likes');
  photoIndex=0;
  if(page==='likes'){
   candidates.splice(candidateIndex,1);candidateIndex=-1;
   incomingTotal=Math.max(0,incomingTotal-1);
   if(incomingTotal&&!candidates.length)await loadLikes();
  }else{candidateIndex++;if(candidateIndex>=100&&!candidates[candidateIndex])await loadCandidates()}
  if((card&&!card.isConnected)||user?.id!==member)return;
  renderDiscover();
  root.querySelector('.profile-card')?.classList.add('decision-in');
  window.scrollTo({top:0,left:0,behavior:'instant'});
}
async function swipe(v){
 if(loading||afterMatch)return;
 const p=candidates[candidateIndex],member=user?.id;
 if(!p||!member||Boolean(p.fictional)!==Boolean(review))return;
 const yes=v==='yes';
 const card=document.getElementById('swipe-card');
 loading=true;
 try{
  if(yes&&quota&&!quota.expires&&!leftToday()&&Date.parse(quota.reset)>Date.now()){
   haptic('threshold');void openPremium();return;
  }
  haptic(yes?'date':'pass');
  const selected=root.querySelector('.swipe-actions [data-value="'+v+'"]');
  const bounce=!reduceMotion()&&selected?.animate?.([{transform:'scale(1)'},{transform:'scale(.91)'},{transform:'scale(1.04)'},{transform:'scale(1)'}],{duration:240,easing:'ease-out'});
  let matchId=null;
  {
   matchId=await rpc('web_swipe',{target:p.id,decision:yes});
   if(bounce)await bounce.finished.catch(()=>{});
   if(user?.id!==member)return;
   if(yes&&quota&&!hasPlus()){quota.used++;await fetchQuota().catch(()=>{})}
  }
  if((card&&!card.isConnected)||user?.id!==member||candidates[candidateIndex]!==p)return;
  if(matchId){
   tabState.clear();
   afterMatch=()=>{
    if(user?.id!==member||!card?.isConnected||candidates[candidateIndex]!==p)return;
    loading=true;
    advanceProfile(card,member).catch(()=>toast('Could not load the next profile.')).finally(()=>{loading=false});
   };
   matchDialog(p,matchId);
   return;
  }
  await advanceProfile(card,member);
  if(yes&&quota&&!leftToday()&&!quota.expires&&user?.id===member&&['discover','likes'].includes(page))void openPremium();
 }catch(e){
  if(e.message==='Daily like limit reached'){if(quota)quota.used=quota.daily;void openPremium()}
  else toast(e.message||'Could not save swipe.');
 }finally{loading=false}
}
let overlayScroll=0;
let dialogOpener=null;
function dialog(html){
 premiumRequest++;
 if(!overlay.firstElementChild){dialogOpener=document.activeElement;overlayScroll=window.scrollY;document.body.style.top=-overlayScroll+'px';document.documentElement.classList.add('modal-open');root.inert=true}
 overlay.innerHTML=`<div class="dialog-bg"><section class="dialog" role="dialog" aria-modal="true">${html}</section></div>`;
 const title=overlay.querySelector('h1,h2');
 if(title){title.id=title.id||'dialog-title';overlay.querySelector('[role=dialog]').setAttribute('aria-labelledby',title.id)}
 overlay.querySelector('button')?.focus({preventScroll:true})}
function closeDialog(){
 premiumRequest++;
 if(!overlay.firstElementChild)return;
 const advance=overlay.querySelector('[data-action="match-chat"]')?afterMatch:null;
 afterMatch=null;
 overlay.innerHTML='';root.inert=false;document.documentElement.classList.remove('modal-open');document.body.style.top='';window.scrollTo(0,overlayScroll);if(dialogOpener?.isConnected)dialogOpener.focus?.({preventScroll:true});dialogOpener=null;advance?.();
}
function matchDialog(p,id){
 dialog(`<div class="match-celebration">
 <div class="match-pair" aria-hidden="true">${avatar(profile)}${avatar(p)}<img src="favicon.svg" alt="" width="40" height="40"></div>
 <h2 id="match-title">It’s a FoodDate!</h2>
 <p>You and ${E(p.name)} matched. What’s on the menu?</p>
 <button class="btn full" data-action="match-chat" data-value="${E(id)}">Start chatting</button>
 <button class="btn secondary full" data-action="close-dialog">Keep discovering</button>
 </div>`);
 overlay.querySelector('.dialog').setAttribute('aria-labelledby','match-title');
}
async function openMatch(id){if(page!=='matches'||!matches.some(m=>m.id===id))return;inboxScroll=window.scrollY;currentMatch=id;messages=[];meetups=[];
 try{await loadMessages(id)}catch(err){if(currentMatch===id)currentMatch=null;throw err}
 if(page==='matches'&&currentMatch===id)renderMatches()}
async function removeMatch(){clearTabs();const id=currentMatch;if(!id||targetPerson()?.id!==safetyTarget?.id)return;
 if(review)review.action('remove_match',{match_to_remove:id});else{const {error:e}=await db.rpc('remove_match',{match_to_remove:id});if(e)throw e}currentMatch=null;messages=[];await loadMatches();closeDialog();renderMatches();refreshAlerts();toast('Match removed.')}
async function uploadPhoto(file){if(!file||setupBusy||photoBusy)return;const target=draft;photoBusy=true;try{if(!file.type.startsWith('image/'))throw Error('Choose an image file.');if(file.size>20*1024*1024)throw Error('Choose an image smaller than 20 MB.');const bitmap=await createImageBitmap(file);const scale=Math.min(1,1000/Math.max(bitmap.width,bitmap.height));const canvas=document.createElement('canvas');canvas.width=Math.max(1,Math.round(bitmap.width*scale));canvas.height=Math.max(1,Math.round(bitmap.height*scale));const ctx=canvas.getContext('2d');ctx.fillStyle='#fff';ctx.fillRect(0,0,canvas.width,canvas.height);ctx.drawImage(bitmap,0,0,canvas.width,canvas.height);bitmap.close();if(draft!==target)return;const url=canvas.toDataURL('image/jpeg',.72);draft.photos[Math.min(photoSlot,draft.photos.length)]=url;renderSetup()}finally{photoBusy=false}}
async function storePhoto(blob){const path=`${user.id}/${crypto.randomUUID()}.jpg`;const {error:e}=await db.storage.from('profile-photos').upload(path,blob,{contentType:'image/jpeg'});if(e)throw e;return path}

const authReturn='https://fooddate.app/';
function forgotPassword(){
 const address=document.getElementById('email')?.value.trim()||'';
 dialog(`<h2>Reset your password</h2><p>Enter your FoodDate email to request a reset link.</p>
 <form id="request-reset"><div class="field"><label for="reset-email">Email address</label><input type="email" id="reset-email" name="email" autocomplete="email" value="${E(address)}" required></div>
 <p role="alert" class="notice"></p><button class="btn full" type="submit">Send reset link</button>
 <button class="btn secondary full" type="button" data-action="close-dialog">Cancel</button></form>`);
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
async function authSubmit(form){const fd=new FormData(form),email=String(fd.get('email')).trim().toLowerCase(),pass=String(fd.get('password'));if(email===reviewerEmail)return startReview(pass);{const result=await db.auth.signInWithPassword({email,password:pass});if(result.error)throw result.error;user=result.data.user}await loadProfile()}
async function createAccount(){const email=credentials.email.trim().toLowerCase(),pass=credentials.password;{const result=await db.auth.signUp({email,password:pass,options:{emailRedirectTo:authReturn,data:{terms_version:'2026-12-16',adult_confirmed:true}}});if(result.error)throw result.error;if(!result.data.session){const saved=rememberPending(email);signupOpen=false;credentials={email:'',password:'',consent:false};draft=null;renderAuth();document.getElementById('email').value=email;error(saved?'Check your email to confirm your account, then log in here to finish creating your profile.':'Check your email to confirm your account, then log in. You may need to enter your profile details again.');window.scrollTo(0,0);return}user=result.data.user}signupOpen=false;credentials={email:'',password:'',consent:false};try{await saveProfile()}catch(e){renderSetup();throw e}}
async function logout(){resetViewState();
 clearTabs();
 usageCommand('off');
 if(review){
  try{sessionStorage.removeItem(reviewKey)}catch{}
  localFilters.delete(locationKey());
  try{for(const k of [pinKey(),locationKey(),'fooddate-read-'+user.id])localStorage.removeItem(k)}catch{}
  review=null;clearAlerts();stopPoll();viewRequest++;matchRequest++;afterMatch=null;closeDialog();photoLinks.clear();warmPhotos.clear();
  profile=user=draft=quota=currentMatch=safetyTarget=null;matches=[];messages=[];meetups=[];plannedDates=[];candidates=[];
  incomingTotal=likesExpiry=candidateIndex=photoIndex=0;loading=editing=signupOpen=checkoutReady=false;page='discover';renderAuth();return;
 }
 plannedDates=[];matchRequest++;if(pushDevice())await syncDevice('disable').catch(()=>pushCommand('disable').catch(()=>{}));clearAlerts();candidates=[];likesExpiry=0;incomingTotal=0;quota=null;checkoutReady=false;stopPoll();photoLinks.clear();warmPhotos.clear();{const {error:e}=await db.auth.signOut();if(e)throw e}user=null;profile=null;draft=null;editing=false;signupOpen=false;credentials={email:'',password:'',consent:false};clearPending();currentMatch=null;messages=[];closeDialog();renderAuth()}
let photoSlot=0;
let safetyTarget=null;
const reasonOptions=['Harassment or abuse','Inappropriate photo or text','Underage user','Fake profile or scam','Copyright or intellectual property','Other'];
const legalLinks=()=>`<div class="legal-links"><button class="safety-link" data-action="legal" data-value="privacy">Privacy policy</button><button class="safety-link" data-action="legal" data-value="terms">Terms & guidelines</button><button class="safety-link" data-action="legal" data-value="support">Support</button></div>`;
function legal(kind){let title='',body='';const contact=`<a href="mailto:${E(SUPPORT_EMAIL)}">${E(SUPPORT_EMAIL)}</a>`;const operator=`<p>${E(OPERATOR)}<br>${E(OPERATOR_ADDRESS)}<br>${E(SITE_DOMAIN)}<br>${contact}</p>`;if(kind==='privacy'){title='Privacy policy';body=`<p class="muted small">Last updated: 19 December 2026</p><h3>1. Data controller</h3><p>${E(OPERATOR)}, Switzerland<br>${contact}</p><p>For the postal address, see section 1 of the Terms &amp; guidelines.</p><h3>2. Information we process</h3><p>FoodDate processes your email address, account information, name, birthdate, gender, dating preferences, food and drink preferences, payment preferences, country, city, profile photos, swipes, matches, messages, meetup proposals, blocks and safety reports as applicable. We record recent activity while the app is open and display online or last seen status to eligible members. FoodDate+ members can see who liked them before matching. If you turn on Android notifications, FoodDate stores a device token and sends generic alerts through Firebase Cloud Messaging. You can disable them in Settings. City suggestions use GeoNames (geonames.org, CC BY 4.0), filtered and grouped by country. Dating preferences may reveal sensitive information about your sexual orientation.</p><h3>3. How we use your information</h3><h3>Optional usage analytics</h3><p>With your permission, Google Analytics for Firebase helps us understand which features people use. It receives actions, screens, platform, device and session information and uses cookies or app identifiers. Our click events exclude messages, profile details, typed text and tap positions. We do not record your screen. Analytics is off by default. You can change your choice here for this account on this device.</p>${usageControl()}<p>We use this information to provide account access, create and display profiles, suggest potential dates, enable mutual matches, facilitate messaging and meetup planning, maintain safety and respond to support requests. FoodDate does not process restaurant payments. For optional FoodDate+ purchases, Stripe processes payment details. We use an account identifier, checkout reference and payment status to activate and manage access. This version does not include advertising, advertising trackers or precise GPS location collection. We do not sell personal data.</p><h3>4. Who can see your information</h3><p>Eligible members can see your dating profile. Your matches can see messages and meetup proposals you share with them. Your email is not displayed on your profile. Other members see your age, never your full birthdate. Profile photos are stored privately. Anyone with a temporary photo link can view it until it expires. Authorized service providers and personnel may process information as necessary to operate the service, investigate reports or comply with legal obligations.</p><h3>5. Storage and service providers</h3><p>FoodDate uses Supabase for live account authentication, application data and profile photo storage. The live app loads its Supabase client library from esm.sh. Website hosting and these providers may process technical connection data, including IP addresses. Supabase may use subprocessors to provide its services. See the <a href="https://supabase.com/legal/customer-resources/data-processing-addendum" target="_blank" rel="noopener noreferrer">Supabase Data Processing Addendum</a> and <a href="https://supabase.com/legal/privacy-resources/data-residency-and-transfers-faq" target="_blank" rel="noopener noreferrer">data residency and transfers information</a>. The project region, countries of processing and applicable transfer safeguards must be confirmed before public launch.</p>${''}<h3>6. Retention and deletion</h3><p>You can edit your profile or request permanent account deletion in Settings. Data is retained only for as long as necessary for the service, safety investigations, legal obligations or the establishment and defence of legal claims. Deletion is subject to successful backend processing and applicable legal retention requirements. Deleted data may remain in backups until the relevant backup retention period expires. Safety reports may be retained separately where necessary for investigation or legal obligations. The backup and safety report retention periods must be confirmed before public launch. Copies held independently by other members may remain.</p><h3>7. Your privacy rights</h3><p>Subject to applicable law, you may request access to your personal data, correction, deletion, a copy or transfer of your data where applicable, or object to or request restrictions on processing. You may withdraw consent where processing relies on consent. Send privacy requests to ${contact}. We may need to verify your identity. You may also contact the Swiss Federal Data Protection and Information Commissioner (FDPIC) at <a href="https://www.edoeb.admin.ch/" target="_blank" rel="noopener noreferrer">edoeb.admin.ch</a> or another competent authority.</p><h3>8. Changes and contact</h3><p>We will update this policy when our practices change and provide notice or request renewed consent where required. For questions or privacy requests, contact ${contact}.</p>`}else if(kind==='terms'){title='Terms & community guidelines';body=`<p class="muted small">Last updated: 16 December 2026</p><h3>1. Operator</h3>${operator}<h3>2. Eligibility and accounts</h3><p>FoodDate is for adults aged 18 and over. Provide accurate profile information and use only photos and content you have permission to share. Keep your login details secure.</p><h3>3. Dating and meetups</h3><p>FoodDate helps people discover potential dates and arrange food and drink meetups. A match or accepted meetup does not create an obligation to attend, pay for a meal or enter a relationship. Payment preferences refer only to ordinary food and drink expenses. FoodDate does not process restaurant payments or make restaurant reservations. Meet in public, communicate your boundaries and never share financial information with strangers. FoodDate does not guarantee the identity, conduct or availability of other members.</p><h3>4. Community standards</h3><p>Harassment, threats, hate speech, nudity, sexual exploitation, child sexual abuse or exploitation, scams, impersonation, spam, solicitation of paid sexual services and intellectual property infringement are prohibited. Do not publish another person's private information without permission.</p><h3>5. Safety and moderation</h3><p>Report violations from a profile or conversation. Block members to prevent further contact. FoodDate may investigate reports, remove prohibited content or restrict or terminate accounts for violations. Contact ${contact} for safety concerns, copyright complaints or requests to review moderation decisions.</p><h3>6. Account termination</h3><p>You may stop using FoodDate and delete your account through Settings. Any retention of information is governed by the privacy policy and applicable law.</p><h3>FoodDate+</h3><p>FoodDate+ is a one-time web purchase. The price and duration appear before checkout. Access begins after payment verification and does not renew automatically. Likes are unlimited while your pass is active. Unused likes do not roll over. A refund ends FoodDate+ access. Contact ${contact} for purchase support.</p><h3>7. Applicable law</h3><p>These terms are governed by Swiss law, subject to mandatory consumer protections and other applicable legal rights. Nothing in these terms excludes liability or rights that cannot legally be excluded.</p><h3>8. Contact</h3><p>For questions about these terms, contact ${contact}.</p>`}else{title='Help & support';body=`<p>For account, privacy, safety and copyright concerns, contact ${contact}.</p><p>To report a member, use the menu on their profile or in chat. Include relevant details without sharing unnecessary private information.</p>`}dialog(`<h2>${title}</h2>${body}<button class="btn secondary full" data-action="close-dialog">Close</button>`)}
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
function settingSymbol(action,value){
 const paths={
  edit:'M4 16 16 4a3 3 0 0 1 4 4L8 20l-5 1Z M14 6l4 4',
  story:'M5 9H4v12h16V9h-1M12 15V2m-4 4 4-4 4 4',
  password:'M5 10h14v11H5zM8 10V7a4 4 0 1 1 8 0v3m-4 4v3',
  blocked:'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M6 6l12 12',
  privacy:'M12 2 4 5v6q0 7 8 11 8-4 8-11V5Z M9 12l2 2 4-5',
  terms:'M5 3h10l4 4v14H5zM9 11h6m-6 4h6',
  support:'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M9 9a3 3 0 1 1 5 2l-2 2v1m0 3h.1',
  feedback:'M4 4h16v13H9l-5 4ZM8 9h8m-8 4h5',
  logout:'M10 3H4v18h6m0-9h11m-4-4 4 4-4 4',
  'delete-account':'M3 6h18M9 6V3h6v3M6 6l1 15h10l1-15m-8 5v6m4-6v6'
 };
 const path=paths[action==='legal'?value:action];
 return path?`<svg class="setting-symbol" aria-hidden="true" viewBox="0 0 24 24"><path d="${path}"/></svg>`:'';
}
function settingsRow(label,action,value='',danger=false){return `<button class="setting-row ${danger?'danger':''}" data-action="${action}" data-value="${value}">${settingSymbol(action,value)}<span>${label}</span>${rowArrow}</button>`}
const androidClient=nativeApp&&/Android/i.test(navigator.userAgent);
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
function drawStory(canvas,image,person,night,city,dislikes=false){
 const c=canvas.getContext('2d');
 const paper=night?'#121318':'#ffffff',ink=night?'#ffffff':'#131419',accent=night?'#ff536c':'#df1839';
 function line(text,x,y,width,size,color,weight=700,align='left'){
  c.textAlign=align;c.fillStyle=color;
  const font=()=>{c.font=weight+' '+size+'px Arial, sans-serif'};
  font();
  while(size>42&&c.measureText(text).width>width){size-=2;font()}
  const chars=Array.from(text);
  if(c.measureText(text).width>width){
   while(chars.length&&c.measureText(chars.join('')+'…').width>width)chars.pop();
   text=chars.join('')+'…';
  }
  c.fillText(text,x,y,width);
 }
 const w=image.naturalWidth||image.width,h=image.naturalHeight||image.height;
 const scale=Math.max(1080/w,1210/h);
 c.fillStyle=paper;c.fillRect(0,0,1080,1920);
 c.save();c.beginPath();c.rect(0,0,1080,1210);c.clip();
 c.drawImage(image,(1080-w*scale)/2,(1210-h*scale)*.34,w*scale,h*scale);
 const shade=c.createLinearGradient(0,640,0,1210);
 shade.addColorStop(0,'#090b1000');shade.addColorStop(1,'#090b10db');
 c.fillStyle=shade;c.fillRect(0,640,1080,570);
 const age=yearsOld(person.birthdate)||person.age;
 line(person.name.trim().split(/\s+/)[0]+(age?', '+age:''),72,city?1027:1095,936,116,'#fff');
 if(city)line(person.city,76,1102,930,50,'#fff',400);
 c.restore();
 const food=(person.likes||[]).join(', ').replace(/\s+/g,' ').trim()||'Good food and good company';
 const both=dislikes&&person.dislikes?.length;
 function heading(text,y){
  c.fillStyle=accent;c.fillRect(74,y-17,46,7);
  line(text,140,y,860,36,accent);
 }
 heading(both?'ALWAYS YES TO':'TAKE ME OUT FOR',1294);
 if(both){
  line(food,72,1373,936,66,ink);
  heading('I’LL PASS ON',1455);
  line(person.dislikes.join(', '),72,1534,936,66,ink);
 }else{
  const words=food.split(' ');
  c.font='700 88px Arial, sans-serif';
  let split=0,best=Infinity;
  if(c.measureText(food).width>936){
   for(let i=1;i<words.length;i++){
    const width=Math.max(c.measureText(words.slice(0,i).join(' ')).width,c.measureText(words.slice(i).join(' ')).width);
    if(width<best){split=i;best=width}
   }
  }
  line(split?words.slice(0,split).join(' '):food,70,split?1400:1430,936,split?82:98,ink);
  if(split)line(words.slice(split).join(' '),70,1494,936,82,ink);
 }
 c.fillStyle=night?'#36373c':'#e7e8ed';c.fillRect(72,1580,936,2);
 c.save();c.translate(485,1611);c.scale(.42,.42);
 c.fillStyle=accent;
 c.fill(new Path2D('M64 32C47 4 10 16 10 46C10 70 35 92 60 111Q64 114 68 111C93 92 118 70 118 46C118 16 81 4 64 32Z'));
 c.translate(64,63);c.rotate(-42*Math.PI/180);c.fillStyle=paper;c.strokeStyle=paper;c.lineCap='round';c.lineWidth=4;
 c.fill(new Path2D('M-9-26H9V-23Q9-18 4-16Q2.5-15 2.5-12L4 28A4 4 0 0 1-4 28L-2.5-12Q-2.5-15-4-16Q-9-18-9-23Z'));
 c.stroke(new Path2D('M-7-25V-38M0-25V-38M7-25V-38'));c.rotate(84*Math.PI/180);
 c.fill(new Path2D('M0-40C-5.6-40-10-32-10-25C-10-20-7-17-4-16Q-2.5-15-2.5-12L-4 28A4 4 0 0 0 4 28L2.5-12Q2.5-15 4-16C7-17 10-20 10-25C10-32 5.6-40 0-40Z'));c.restore();

 line('Find me on',391,1650,170,33,ink,400,'center');
 line('FoodDate.app',663,1650,235,34,ink,700,'center');
}
let storyOrigin='profile';
let storyRequest=0;
async function openStory(){
 if(!profile||!user||!profile.photos?.length)return;
 const origin=page,screen=root.firstElementChild,requestId=++storyRequest;
 const stage=document.createElement('div');
 let mounted=false;
 const storySource=['settings','likes'].includes(origin)?origin:'profile';
 const person=profile,owner=user.id;
 let index=storySource==='profile'?Math.min(photoIndex,person.photos.length-1):0;
 stage.innerHTML=`<header class="conversation-head settings-head"><button type="button" class="thread-back" data-action="story-back" aria-label="Back">${rowArrow}</button><h1>Instagram Story</h1></header>
 <main class="app settings story-editor">
 <div class="story-stage"><canvas width="1080" height="1920" aria-label="Story preview" hidden></canvas><span role="status">Preparing photo…</span></div>
 <div class="story-photos" aria-label="Choose a photo"></div>
 <div class="story-styles"><button type="button" aria-pressed="true">Light</button><button type="button" aria-pressed="false">Dark</button></div>
 ${person.city?'<label class="usage-control"><input type="checkbox" data-story-city>Show my city</label>':''}
 ${person.dislikes?.length?'<label class="usage-control"><input type="checkbox" data-story-dislikes>Show foods I dislike</label>':''}
 <div class="story-buttons"><button type="button" class="btn" disabled>Share Story</button>${nativeApp?'':'<button type="button" class="btn secondary" disabled>Save image</button>'}</div>
 <p class="small muted">Choose Instagram Stories in the share sheet, or save the image and add it to your Story.</p>
 </main>`;
 const editor=stage.querySelector('.story-editor'),canvas=editor.querySelector('canvas'),status=editor.querySelector('[role=status]');
 const photos=editor.querySelector('.story-photos'),styles=[...editor.querySelectorAll('.story-styles button')],city=editor.querySelector('[data-story-city]'),dislikes=editor.querySelector('[data-story-dislikes]');
 const [share,save]=editor.querySelectorAll('.story-buttons button');
 const alive=()=>requestId===storyRequest&&owner===user?.id&&profile===person&&
  (mounted?editor.isConnected:page===origin&&screen===root.firstElementChild&&!overlay.firstElementChild);
 let night=false,revision=0,blob=null,loaded=null;
 function ready(ok){share.disabled=!ok;if(save)save.disabled=!ok}
 async function paint(){
  const request=++revision;
  ready(false);blob=null;
  const img=photos.children[index]?.querySelector('img');
  if(!img)return;

  try{
   if(img!==loaded)await img.decode();
   if(!alive()||revision!==request)return;
   drawStory(canvas,img,person,night,!!city?.checked,!!dislikes?.checked);
   loaded=img;canvas.hidden=false;status.hidden=true;
   const data=await new Promise(resolve=>canvas.toBlob(resolve,'image/png'));
   if(!alive()||revision!==request)return;
   if(!data)throw Error();
   blob=data;ready(true);
   if(save&&!navigator.canShare?.({files:[new File([blob],'FoodDate.png',{type:'image/png'})]})){
    share.hidden=true;save.className='btn full';
   }
  }catch{
   if(revision!==request||!alive())return;
   if(loaded&&loaded!==img){
    const last=[...photos.children].findIndex(b=>b.firstElementChild===loaded);
    if(last>=0)photos.children[last].click();
    toast('Couldn’t load that photo. Try another.');
   }else{
    canvas.hidden=true;status.hidden=false;status.textContent='Unable to load this photo. Choose another or try again.';
   }
  }
 }
 styles.forEach((button,i)=>button.onclick=()=>{
  night=!!i;styles.forEach((other,j)=>other.setAttribute('aria-pressed',String(i===j)));paint();
 });
 if(city)city.onchange=paint;
 if(dislikes)dislikes.onchange=paint;
 if(save)save.onclick=()=>{
  if(!blob||!alive())return;
  const a=document.createElement('a');a.download='FoodDate.png';a.href=URL.createObjectURL(blob);
  document.body.append(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(a.href),30000);
 };
 share.onclick=async()=>{
  if(!blob||!alive())return;
  const request=revision;ready(false);
  try{
   if(nativeApp){
    const result=await window.flutter_inappwebview.callHandler('fooddateStory',canvas.toDataURL('image/png').split(',')[1]);
    if(!result)throw Error();
   }else await navigator.share({files:[new File([blob],'FoodDate.png',{type:'image/png'})]});
  }catch(e){if(e.name!=='AbortError')toast(save?'Couldn’t share. Save the image instead.':'Couldn’t share this Story. Please try again.')}
  finally{if(request===revision)ready(true)}
 };
 await preparePhotos([person]).catch(()=>{});
 if(!alive())return;
 person.photos.forEach((path,i)=>{
  const button=document.createElement('button'),img=new Image();
  button.type='button';button.setAttribute('aria-label','Photo '+(i+1));button.setAttribute('aria-pressed',String(i===index));
  img.alt='';img.crossOrigin='anonymous';img.src=photoLinks.get(path)?.url||imgURL(path);
  button.append(img);photos.append(button);
  button.onclick=()=>{index=i;[...photos.children].forEach((b,j)=>b.setAttribute('aria-pressed',String(j===i)));paint()};
 });
 // Keep the current screen visible until preview, thumbnails and final actions are ready.
 const thumbs=[...photos.querySelectorAll('img')];
 await Promise.all([paint(),...thumbs.filter((_,i)=>i!==index).map(img=>img.decode().catch(()=>{}))]);
 if(!alive())return;
 mounted=true;storyOrigin=storySource;page='story';stopPoll();viewRequest++;
 root.replaceChildren(...stage.childNodes);
 window.scrollTo(0,0);
}
function renderOwnProfile(){
 photoIndex=0;
 root.innerHTML=`${top()}<main class="app discover-page own-preview profile-tab">${personCard({...profile,id:user.id},true)}</main>`;
 bindGallery();window.scrollTo(0,0);
}
function membershipStatus(checking){
 const active=hasPlus(),ready=!checking&&!!quota;
 const expiry=active?new Date(quota.expires):null;
 const detail=checking?'':!quota?'Try reopening Settings.':active?
  'Active until '+expiry.toLocaleDateString('en-GB',{day:'numeric',month:'short',year:'numeric'})+' at '+expiry.toLocaleTimeString('en-GB',{hour:'2-digit',minute:'2-digit'}):
  quota.daily+' likes per day';
 return `<section class="settings-group plan-info" aria-busy="${checking}" role="status"><h2>Your plan</h2>
 <div class="plan-details${active?' active-plan':''}"><strong>${ready?logo(active?'FoodDate+':'FoodDate Free'):checking?'Checking plan…':'Plan unavailable'}
 ${active&&ready?'<span class="plan-status">Active</span>':''}</strong>
 ${detail?'<small>'+E(detail)+'</small>':''}
 ${ready&&active?'<small>Unlimited likes · See who liked you</small>':''}
 ${ready&&!active&&profile?.moderation_status==='approved'?'<button type="button" class="btn full" data-action="premium">Get FoodDate+</button>':''}</div></section>`;
}
function renderFeedback(){
 root.innerHTML=`<header class="conversation-head settings-head"><button type="button" class="thread-back" data-action="feedback-back" aria-label="Back to settings">${rowArrow}</button><h1>Help improve FoodDate</h1></header><main class="app settings"><form id="feedback-form" class="settings-group"><label class="field" for="feedback-message">What would you like us to improve?</label><textarea class="input" id="feedback-message" name="message" rows="6" maxlength="2000" required placeholder="Share your suggestion…"></textarea><button class="btn full" type="submit">Send feedback</button></form></main>`;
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
function renderSettings(checking=false){root.innerHTML=`<header class="conversation-head settings-head"><button type="button" class="thread-back" data-action="nav" data-value="${settingsOrigin}" aria-label="Back">${rowArrow}</button><h1>Settings</h1></header><main class="app settings"><!--mobile-notice-->${membershipStatus(checking)}${review?`<section class="settings-group"><h2>Test account</h2><p>Profiles, chats and dates are fictional. Nothing is sent to real members and payments are disabled. Signing in again starts fresh.</p>${settingsRow(hasPlus()?'Switch to Free':'Try FoodDate+','review-plan')}</section>`:''}${androidSettings()}<div class="settings-group"><h2>Account</h2><p class="muted small">${E(user.email||'')}</p>${settingsRow('Edit profile','edit')}${settingsRow('Create Instagram Story','story')}${review?'':settingsRow('Change password','password')}</div><div class="settings-group"><h2>Privacy & safety</h2>${settingsRow('Blocked accounts','blocked')}${settingsRow('Privacy policy','legal','privacy')}${settingsRow('Terms & community guidelines','legal','terms')}${settingsRow('Help & support','legal','support')}</div><div class="settings-group">${settingsRow('Help improve FoodDate','feedback')}</div><div class="settings-group"><h2>Account management</h2>${settingsRow('Sign out','logout')}${settingsRow('Delete account permanently','delete-account','',true)}</div></main>`}
async function rpc(name,args={}){
 if(review&&name!=='city_options')return review.action(name,args);
 const {data,error:e}=await db.rpc(name,args);if(e)throw e;return data}
function targetPerson(){return page==='matches'?matches.find(m=>m.id===currentMatch)?.person:candidates[candidateIndex]}
function safetyMenu(){safetyTarget=targetPerson();if(!safetyTarget||(safetyTarget.fictional&&!review))return;dialog(`<h2>${E(safetyTarget.name)}</h2>${page==='matches'&&currentMatch?settingsRow(pinnedChats().has(currentMatch)?'Unpin chat':'Pin chat to top','toggle-pin'):''}${settingsRow('Report profile or conversation','report')}${settingsRow('Block this person','block','',true)}${page==='matches'?settingsRow('Remove match','unmatch'):''}<button class="btn secondary full" data-action="close-dialog">Cancel</button>`)}
async function blockPerson(){clearTabs();const p=safetyTarget;if(!p)return;await rpc('block_person',{target_id:p.id});closeDialog();await navigate(page==='matches'?'matches':'discover');toast('Account blocked.')}
async function blockedList(){const list=await rpc('blocked_people');dialog(`<h2>Blocked accounts</h2>${list.length?list.map(p=>`<div class="setting-row"><span>${E(p.name)}</span><button class="btn ghost" data-action="unblock" data-value="${E(p.id)}">Unblock</button></div>`).join(''):'<p>No blocked accounts.</p>'}<button class="btn secondary full" data-action="close-dialog">Close</button>`)}
async function deleteAccount(password){if(review){toast('Disabled for review account');return}{const {data,error:err}=await db.functions.invoke('delete-account',{body:{confirm:true,password}});if(err||!data?.deleted)throw Error('Account deletion could not finish. Please retry or contact support.');usageCommand('off');if(androidClient){localStorage.removeItem('fooddate-android');await pushCommand('disable').catch(()=>{})}await db.auth.signOut({scope:'local'})}clearAlerts();stopPoll();user=null;profile=null;draft=null;matches=[];messages=[];candidates=[];currentMatch=null;editing=false;page='discover';closeDialog();renderAuth();toast('Account deleted.')}

document.addEventListener('input',e=>{const c=e.target.dataset.credential;if(c)credentials[c]=c==='consent'?e.target.checked:e.target.value;if(e.target.dataset.field&&e.target.matches('input,textarea,select')&&draft)setDraft(e.target.dataset.field,e.target.value)});
document.addEventListener('change',async e=>{if(e.target.id==='birthdate'&&draft)setDraft('birthdate',e.target.value);if(e.target.id==='photo-input'){try{await uploadPhoto(e.target.files[0])}catch(err){error(err.message)}}});
document.addEventListener('keydown',e=>{if(e.target.matches('.photo-slot[data-action]')&&['Enter',' '].includes(e.key)){e.preventDefault();e.target.click()}if(e.key==='Escape'&&overlay.innerHTML)closeDialog()});
document.addEventListener('click',async e=>{const b=e.target.closest('[data-action]');if(!b)return;const a=b.dataset.action,v=b.dataset.value;if(a!=='story'&&page!=='story')storyRequest++;try{switch(a){case'forgot-password':forgotPassword();break;case'reveal':{
 const input=document.getElementById(b.getAttribute('aria-controls'));
 const show=input.type==='password';
 input.type=show?'text':'password';
 b.textContent=show?'Hide':'Show';
 b.setAttribute('aria-pressed',String(show));
 b.setAttribute('aria-label',b.textContent+' password');
 break}
case'make-main':{
 if(setupBusy||photoBusy)break;
 const i=Number(b.dataset.index);
 if(i>0&&i<draft.photos.length){draft.photos.unshift(draft.photos.splice(i,1)[0]);renderSetup()}
 break}
case'play-pairs':playPairs();break;
case'starter':{
 const field=document.querySelector('#chat-form input');
 if(field){if(!field.value.trim()||field.value===field.dataset.starter){field.value=b.textContent;field.dataset.starter=field.value;field.oninput?.()}field.focus()}
 break}
case'retry-init':b.disabled=true;if(nativeApp)await init();else location.reload();break;
case'review-plan':if(review){review.plus=!review.plus;closeDialog();await fetchQuota();if(page==='likes')await navigate('likes');else if(page==='settings')renderSettings();toast(review.plus?'FoodDate+ activated':'Free plan activated')}break;
case'premium':await openPremium();break;case'plan-term':selectPlan(Number(v));break;case'buy-premium':await buyPremium(b);break;case'jump-date':jumpToDate();break;case'propose-meetup':if(pinnedDate())jumpToDate();else proposeMeetup();break;case'meetup-response':b.disabled=true;try{await respondMeetup(b.dataset.id,v)}finally{b.disabled=false}break;case'story':await openStory();break;
case'story-back':page=storyOrigin;if(page==='settings')renderSettings();else if(page==='likes')renderDiscover();else renderOwnProfile();window.scrollTo(0,0);break;
case'feedback':page='feedback';renderFeedback();window.scrollTo(0,0);break;
case'feedback-back':page='settings';renderSettings();window.scrollTo(0,0);break;
case'settings':if(!user||!profile||editing)break;
 if(!quota){
  const screen=root.firstElementChild,origin=page;
  await fetchQuota().catch(()=>{});
  if(!user||screen!==root.firstElementChild||page!==origin||overlay.firstElementChild)break;
  settingsOrigin=page;viewRequest++;stopPoll();page='settings';renderSettings(false);window.scrollTo(0,0);break;
 }
 settingsOrigin=page;viewRequest++;stopPoll();page='settings';renderSettings(false);window.scrollTo(0,0);
 {const panel=root.querySelector('.plan-info'),before=membershipStatus(!quota);
 await fetchQuota();
 if(panel?.isConnected&&page==='settings'&&user){
  const html=membershipStatus(false);
  if(before!==html)panel.outerHTML=html;
 }}break;case'start-signup':startSignup();break;case'exit-setup':if(setupBusy)break;if(signupOpen&&!user){signupOpen=false;credentials={email:'',password:'',consent:false};draft=null;renderAuth();window.scrollTo(0,0)}else if(user&&!profile)await logout();break;case'legal':legal(v);break;case'safety':safetyMenu();break;case'block':dialog(`<h2>Block ${E(safetyTarget.name)}?</h2><p>You will no longer see each other in discovery or be able to chat. Existing matches and messages are removed.</p><button class="btn full" data-action="confirm-block">Block account</button><button class="btn secondary full" data-action="close-dialog">Cancel</button>`);break;case'confirm-block':b.disabled=true;try{await blockPerson()}finally{b.disabled=false}break;case'blocked':await blockedList();break;case'unblock':await rpc('unblock_person',{target_id:v});await blockedList();break;case'report':dialog(`<h2>Report ${E(safetyTarget.name)}</h2><p>Your report is sent to the moderation queue.</p><form id="report-form"><div class="field"><label for="reason">Reason</label><select id="reason" name="reason" required>${reasonOptions.map(x=>`<option>${E(x)}</option>`).join('')}</select></div><div class="field"><label for="details">Details (optional)</label><textarea id="details" name="details" maxlength="2000"></textarea></div><button class="btn full" type="submit">Submit report</button><button type="button" class="btn secondary full" data-action="close-dialog">Cancel</button></form>`);break;case'delete-account':dialog(`<h2>Permanently delete your account?</h2><p>Your profile, photos, matches, messages, meetup proposals and login will be deleted. This cannot be undone. Safety reports may be retained where necessary.</p>${review?'<p class="small muted">Disabled for review account</p>':''}<form id="delete-form"><div class="field"><label for="delete-password">Confirm password</label><input id="delete-password" ${review?'disabled':''} name="password" type="password" required autocomplete="current-password"></div><label class="consent"><input type="checkbox" ${review?'disabled':''} required> I understand this action is permanent.</label><button class="btn full" type="submit" ${review?'disabled':''}>Delete my account</button><button type="button" class="btn secondary full" data-action="close-dialog">Cancel</button></form>`);break;case'password':if(review){toast('The shared reviewer password cannot be changed.');break}dialog(`<h2>Change password</h2><form id="password-form"><div class="field"><label for="old-password">Current password</label><input id="old-password" name="old" type="password" autocomplete="current-password" required></div><div class="field"><label for="new-password">New password</label><input id="new-password" name="new" type="password" autocomplete="new-password" minlength="8" required></div><button class="btn full" type="submit">Update password</button><button type="button" class="btn secondary full" data-action="close-dialog">Cancel</button></form>`);break;case'auth-tab':authTab=v;renderAuth();break;case'push-toggle':b.disabled=true;try{await syncDevice(pushDevice()?'disable':'enable');if(page==='settings'&&user)renderSettings()}finally{b.disabled=false}break;case'logout':await logout();break;case'choice':setDraft(b.dataset.field,v);b.closest('.choice').querySelectorAll('button').forEach(el=>{const active=el===b;el.classList.toggle('selected',active);el.setAttribute('aria-pressed',String(active))});break;case'photo':if(setupBusy||photoBusy)break;photoSlot=+b.dataset.index;document.getElementById('photo-input').click();break;case'location':filterDialog();break;case'clear-location':await applyFilters();break;case'nav':if(!loading)await navigate(v,b.closest('.nav')!==null);break;

case'edit':closeDialog();page='edit';editing=true;draft=structuredClone(profile);step=0;renderSetup();window.scrollTo(0,0);break;case'cancel-edit':if(setupBusy)break;editing=false;draft=structuredClone(profile);page='settings';renderSettings();window.scrollTo(0,0);break;case'photo-index':showPhoto(+b.dataset.index);break;case'swipe':await swipe(v);break;case'refresh-passes':case'refresh':{
 const owner=user?.id;
 b.disabled=true;const label=b.textContent;b.textContent='Checking…';
 try{
  if(a==='refresh-passes')await rpc('reset_discovery_passes');
  if(page!=='discover'||!user||user.id!==owner||editing)return;
  await loadCandidates();
  if(page==='discover'&&user?.id===owner&&!editing){renderDiscover();window.scrollTo(0,0)}
 }
 finally{b.disabled=false;b.textContent=label}break}case'close-dialog':closeDialog();break;case'match-chat':afterMatch=null;closeDialog();await navigate('matches');await openMatch(v);break;case'view-match':viewMatchProfile();break;
case'more-likes':likesShown+=20;renderDiscover();break;
case'open-like':if(!loading&&page==='likes'&&likesExpiry>Date.now()&&candidates[+v]){likesScroll=window.scrollY;candidateIndex=+v;photoIndex=0;renderDiscover();window.scrollTo(0,0)}break;
case'back-likes':if(!loading){candidateIndex=-1;renderDiscover();window.scrollTo(0,likesScroll)}break;
case'match-profile':viewMatchProfile(v);break;
case'toggle-pin':togglePin();break;case'open-date':await openMatch(v);
 if(currentMatch===v)document.getElementById('invitation-'+b.dataset.invitation)?.scrollIntoView({block:'center',behavior:'instant'});
 break;case'open-match':await openMatch(v);break;case'close-chat':currentMatch=null;generation++;messages=[];renderMatches();window.scrollTo(0,inboxScroll);
 await loadMatches().catch(()=>{});if(page==='matches'&&!currentMatch)renderMatches();break;case'unmatch':dialog(`<h2>Remove this match?</h2><p>Your conversation will be deleted for both people. You won’t be able to undo this.</p><button class="btn full" data-action="confirm-unmatch">Remove match</button><button class="btn secondary full" data-action="close-dialog">Cancel</button>`);break;case'confirm-unmatch':b.disabled=true;try{await removeMatch()}finally{b.disabled=false}break}}catch(err){error(err.message||'Something went wrong.')}});
document.addEventListener('submit',async e=>{e.preventDefault();const form=e.target;const btn=form.querySelector('button[type=submit]');if(btn?.disabled)return;if(btn)btn.disabled=true;try{if(form.id==='request-reset')await requestReset(form);else if(form.id==='finish-reset')await finishReset(form);else if(form.id==='feedback-form'){await sendFeedback(form)}else if(form.id==='location-form'){await applyFilters(form)}else if(form.id==='setup-form'){if(setupBusy||photoBusy){error('Please finish adding your photo first.');return}const invalid=validateSetup();if(invalid){setupError(...invalid);return}error('');setupBusy=true;try{if(editing){
 const save=form.querySelector('.setup-submit');
 form.inert=true;save.textContent='Saving…';
 try{await saveProfile();toast('Profile saved.')}
 finally{form.inert=false;save.textContent='Save changes'}
}else if(signupOpen&&!user)await createAccount();else await saveProfile();window.scrollTo(0,0)}finally{setupBusy=false}}else if(form.id==='auth-form'){
 const timer=setTimeout(()=>{if(btn.isConnected)btn.textContent='Logging in…'},250);
 try{await authSubmit(form)}finally{clearTimeout(timer);btn.textContent='Log in'}
}else if(form.id==='meetup-form'){await submitMeetup(form)}else if(form.id==='delete-form'){await deleteAccount(String(new FormData(form).get('password')||''))}else if(form.id==='report-form'){const f=new FormData(form);const r={target_id:safetyTarget.id,reason:String(f.get('reason')),details:String(f.get('details')),related_match:page==='matches'?currentMatch:null};await rpc('report_person',r);dialog(`<h2>Report ${'submitted'}</h2><p>${review?'Demo only. No report was sent.':'Your report is in the moderation queue.'} You can also block this member.</p><button class="btn full" data-action="block">Block member</button><button class="btn secondary full" data-action="close-dialog">Close</button>`)}else if(form.id==='password-form'){if(review)throw Error('Reviewer password is fixed.');const f=new FormData(form),old=String(f.get('old')),next=String(f.get('new'));{const {error:e}=await db.auth.signInWithPassword({email:user.email,password:old});if(e)throw Error('Incorrect current password.');const {error:err}=await db.auth.updateUser({password:next});if(err)throw err}closeDialog();toast('Password updated.')}else if(form.id==='chat-form'){const body=String(new FormData(form).get('message')).trim();const id=currentMatch,owner=user.id;if(!body||!id||form.dataset.chat!==id)return;if(review)review.send({match_id:id,body});else{const {error:e}=await db.from('messages').insert({match_id:id,sender:user.id,body});if(e)throw e}
 if(owner!==user?.id)return;
 const sent=matches.find(m=>m.id===id);
 if(sent){sent.last=body;matches=[sent,...matches.filter(m=>m!==sent)]}
 const composer=form.elements.namedItem('message');
 if(chatDrafts.get(id)?.trim()===body)chatDrafts.delete(id);
 if(composer.value.trim()===body)form.reset();
 if(currentMatch===id){await loadMessages(id);renderMessages(true)}}}catch(err){error(err.message||'Something went wrong.')}finally{if(btn)btn.disabled=false}});
let authSubscription;
function sessionEnded(){
 recoveryOwner=null;
 if(!user||review)return;
 resetViewState();clearTabs();stopPoll();clearAlerts();viewRequest++;matchRequest++;afterMatch=null;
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
 try{{const sdk='https://esm.sh/@supabase/supabase-js@2';const {createClient}=await Promise.race([import(initAttempt++?sdk+'?retry='+initAttempt:sdk),new Promise((_,reject)=>setTimeout(()=>reject(Error('Network timeout')),12000))]);db=createClient(SUPABASE_URL,SUPABASE_KEY);watchSession(db);const {data,error:e}=await db.auth.getSession();if(e&&e.status!==401&&!['session_not_found','refresh_token_not_found','refresh_token_already_used'].includes(e.code))throw e;user=data.session?.user||null}if(expired&&!user){history.replaceState(null,'',location.pathname);renderAuth();error('This email link has expired. Request a new link.');return}
 if(user&&(reset||recoveryOwner===user.id)){showRecovery();return}
 if(user){await loadProfile();await handleReturn().catch(()=>toast('Check Settings for your current plan.'))}else{const saved=reviewTab();if(saved)await openReviewTab(saved);else renderAuth()} }catch(e){
 stopPoll();user=null;profile=null;
 root.innerHTML='<main class="auth"><section class="status-panel" role="alert"><h2>FoodDate couldn’t load</h2><p>Check your connection and try again.</p><button class="btn" data-action="retry-init">Try again</button></section></main>';
}}init();
</script></body></html>
''';
