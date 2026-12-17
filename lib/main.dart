import 'dart:convert';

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
    'This mobile version offers free features only. Additional features are available in the web version.';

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
            ColoredBox(
              color: Colors.white,
              child: Center(
                child: const Image(
                  image: splash,
                  width: 112,
                  height: 112,
                  semanticLabel: 'FoodDate',
                ),
              ),
            ),
        ],
      );
    },
  );
}

// Shared FoodDate interface. Generate the static website with tool/package_web.sh.
const foodDatePage = r'''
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
:root{--bg:#fbf8f3;--paper:#fffdf9;--ink:#26221e;--muted:#827970;--line:#e9e1d7;--red:#b83c2e;--redlight:#f8e5df;--green:#35654b;--greenlight:#e9efe6;--shadow:0 16px 55px #3b2a1710;--r:20px}*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font-family:Arial,Helvetica,sans-serif;-webkit-font-smoothing:antialiased}button,input,select,textarea{font:inherit}button{cursor:pointer}button:disabled{opacity:.45;cursor:not-allowed}button:focus-visible,a:focus-visible,input:focus-visible,select:focus-visible,textarea:focus-visible{outline:2px solid var(--red);outline-offset:3px}button{border:0}a{color:inherit}h1,h2,h3,p{margin:0}h1,h2,h3{letter-spacing:-.045em}h1{font-size:clamp(34px,6vw,53px);line-height:1.03}h2{font-size:29px;line-height:1.1}h3{font-size:19px}p{line-height:1.5}.muted{color:var(--muted)}.small{font-size:13px}.eyebrow{font-size:11px;text-transform:uppercase;letter-spacing:.13em;font-weight:700;color:var(--red)}.logo{font-size:34px;font-weight:800;letter-spacing:-.09em;color:var(--red);line-height:1;text-decoration:none;white-space:nowrap}.logo span{color:var(--ink)}.top{height:76px;padding:0 max(24px,calc((100vw - 1120px)/2));display:flex;align-items:center;justify-content:space-between;border-bottom:1px solid var(--line);background:var(--bg);position:sticky;top:0;z-index:10}.top .logo{font-size:30px}.nav{display:flex;gap:5px}.nav button{background:transparent;color:var(--muted);padding:12px 17px;border-radius:12px;font-size:14px;display:flex;align-items:center;gap:7px}.nav button.active{background:var(--redlight);color:var(--red);font-weight:700}.nav svg,.icon svg{width:21px;height:21px;stroke:currentColor;fill:none;stroke-width:1.7;stroke-linecap:round;stroke-linejoin:round}.btn{background:var(--red);color:#fff;padding:15px 20px;border-radius:12px;font-weight:700;min-height:50px;display:inline-flex;align-items:center;justify-content:center;gap:8px}.btn.secondary{background:var(--paper);color:var(--ink);border:1px solid var(--line)}.btn.ghost{background:transparent;color:var(--red);padding:10px;min-height:0}.btn.full{width:100%}.field{display:grid;gap:8px;margin:0 0 17px}.field label,.field-label{font-weight:700;font-size:13px}.field input,.field select,.field textarea,.input{width:100%;background:var(--paper);border:1px solid var(--line);border-radius:12px;padding:14px;color:var(--ink);min-height:49px}.field input:focus,.input:focus{border-color:var(--red)}.grid2{display:grid;grid-template-columns:1fr 1fr;gap:12px}.notice{border:1px solid #e8bcb0;background:var(--redlight);color:#8b2d20;padding:12px 14px;border-radius:12px;font-size:13px;margin:12px 0}.notice:empty{display:none}.auth{min-height:100dvh;display:grid;grid-template-columns:1fr 1fr}.auth-side{background:#ead8c5;display:flex;flex-direction:column;justify-content:space-between;padding:clamp(30px,6vw,84px);position:relative;overflow:hidden}.auth-side:before{content:"";position:absolute;width:440px;height:440px;border:1px solid #b83c2e33;border-radius:50%;right:-180px;top:-150px;box-shadow:0 0 0 36px #b83c2e0b,0 0 0 76px #b83c2e08;pointer-events:none}.auth-illustration{width:100%;max-width:420px;align-self:center;margin:25px 0}.auth-copy{max-width:460px;position:relative}.auth-copy p{margin-top:16px;color:#625348;font-size:17px;max-width:340px}.auth-main{display:grid;place-items:center;padding:36px 24px}.auth-box{width:100%;max-width:390px}.auth-box h2{margin:12px 0 8px;font-size:36px}.auth-box>p{margin-bottom:26px}.tabs{display:flex;background:#eee7df;padding:4px;border-radius:12px;margin:20px 0}.tabs button{width:50%;padding:11px;border-radius:9px;background:transparent;color:var(--muted);font-weight:700}.tabs button.active{background:var(--paper);color:var(--ink);box-shadow:0 1px 5px #00000009}.auth-note{text-align:center;margin-top:17px;font-size:12px;color:var(--muted)}.mobile-logo{display:none}.setup{max-width:720px;margin:auto;padding:35px 24px 120px}.setup-header{display:flex;justify-content:space-between;align-items:center;margin-bottom:22px}.progress{display:flex;gap:6px;margin-bottom:30px}.progress i{height:4px;flex:1;border-radius:4px;background:var(--line)}.progress i.on{background:var(--red)}.setup h1{font-size:36px;margin:8px 0 10px}.setup .intro{margin-bottom:28px;color:var(--muted)}.setup-footer{position:fixed;bottom:0;left:0;right:0;padding:13px 24px calc(13px + env(safe-area-inset-bottom));background:var(--bg);border-top:1px solid var(--line);z-index:12}.setup-footer-inner{max-width:672px;margin:auto;display:flex;gap:10px;align-items:center}.setup-footer .btn:last-child{flex:1}.photos{display:grid;grid-template-columns:repeat(3,1fr);gap:10px;margin-bottom:24px}.photo-slot{aspect-ratio:4/5;border:1px dashed #c9bbae;border-radius:15px;position:relative;overflow:hidden;background:#f1ebe2;display:flex;align-items:center;justify-content:center;color:var(--muted);flex-direction:column;gap:7px;font-size:12px;cursor:pointer}.photo-slot img{width:100%;height:100%;object-fit:cover}.photo-slot .remove{position:absolute;right:6px;top:6px;width:28px;height:28px;border-radius:50%;background:#fff;color:var(--ink);font-size:18px;z-index:2}.photo-slot .plus{font-size:28px;font-weight:300}.food-section{padding:19px 0;border-bottom:1px solid var(--line)}.food-section h3{margin-bottom:12px;font-size:17px;letter-spacing:-.02em}.chips{display:flex;flex-wrap:wrap;gap:8px}.chip{border:1px solid var(--line);border-radius:100px;background:var(--paper);color:var(--ink);font-size:13px;padding:9px 13px;white-space:normal;overflow-wrap:anywhere;max-width:100%;display:inline-flex;align-items:center;gap:6px}.chip.like{background:var(--greenlight);border-color:#b5cbb5;color:var(--green);font-weight:700}.chip.dislike{background:var(--redlight);border-color:#e6b5aa;color:var(--red);font-weight:700}.choice{display:flex;gap:8px;flex-wrap:wrap;margin-bottom:18px}.choice button{border:1px solid var(--line);border-radius:12px;padding:13px 15px;background:var(--paper);color:var(--ink);text-align:left}.choice button.selected{border-color:var(--red);background:var(--redlight);color:var(--red);font-weight:700}.custom{display:flex;gap:8px;margin-top:16px}.custom .input{flex:1;min-width:0}.app{max-width:1120px;margin:auto;padding:36px 24px 100px}.app-heading{display:flex;justify-content:space-between;align-items:end;gap:10px;margin-bottom:25px}.app-heading h1{font-size:38px}.discover-layout{display:grid;grid-template-columns:minmax(0,480px) minmax(0,300px);gap:36px;justify-content:center;align-items:start}.side-info{padding:24px;background:#f1ebe2;border-radius:var(--r);margin-top:0}.side-info h3{margin:9px 0}.side-info p{font-size:14px;color:var(--muted)}.side-info .rule{border-top:1px solid #ded3c6;margin:20px 0}.profile-card{background:var(--paper);border:1px solid var(--line);border-radius:24px;overflow:hidden;box-shadow:var(--shadow);touch-action:pan-y;position:relative;transition:transform .17s,opacity .17s}.profile-photo{height:clamp(240px,38vh,350px);position:relative;overflow:hidden;background:#e3c8b4;display:grid;place-items:center}.profile-photo img{width:100%;height:100%;object-fit:cover;object-position:center 36%;position:absolute;inset:0}.avatar-fallback{font-size:70px;color:#fff8;position:absolute;font-weight:700}.photo-dots{position:absolute;top:14px;left:14px;right:14px;display:flex;gap:5px;z-index:2}.photo-dots button{height:4px;background:#ffffff66;flex:1;padding:0;border-radius:4px}.photo-dots button.on{background:white}.photo-arrow{position:absolute;top:45%;background:#ffffffd9;color:var(--ink);border-radius:50%;width:34px;height:34px;font-size:22px;z-index:2}.photo-arrow.prev{left:12px}.photo-arrow.next{right:12px}.swipe-stamp{position:absolute;top:40px;z-index:4;font-size:26px;font-weight:800;padding:8px 15px;border:3px solid;border-radius:7px;transform:rotate(-12deg);display:none;background:#fffdf9dd}.swipe-stamp.yes{left:20px;color:var(--green)}.swipe-stamp.no{right:20px;color:var(--red);transform:rotate(12deg)}.profile-body{padding:23px}.person-title{display:flex;justify-content:space-between;gap:8px;align-items:start}.person-title h2{font-size:31px}.location{font-size:13px;color:var(--muted);margin-top:6px}.compat{color:var(--green);background:var(--greenlight);font-size:12px;padding:8px 10px;border-radius:9px;white-space:nowrap;font-weight:700}.food-profile{margin-top:21px}.food-profile h3{font-size:14px;letter-spacing:0;margin-bottom:9px}.food-profile .chip{font-size:12px;padding:7px 10px}.food-profile .chip.shared{outline:1px solid #8eaf91}.pay{padding:14px 0 0;border-top:1px solid var(--line);margin-top:19px;font-size:13px;display:flex;align-items:center;justify-content:space-between;gap:10px}.pay strong{text-align:right}.swipe-actions{display:flex;gap:12px;margin:16px 0 0}.swipe-actions .btn{flex:1;border-radius:14px;min-height:55px}.swipe-actions .btn.secondary{color:var(--muted)}.empty{text-align:center;border:1px dashed var(--line);border-radius:20px;background:var(--paper);padding:48px 25px}.empty .big{font-size:40px;margin-bottom:16px}.empty p{font-size:14px;color:var(--muted);margin:10px auto 20px;max-width:350px}.match-layout{display:grid;grid-template-columns:310px minmax(0,1fr);border:1px solid var(--line);background:var(--paper);border-radius:20px;overflow:hidden;min-height:560px;height:min(70vh,760px)}.match-list{border-right:1px solid var(--line);overflow:auto}.match-list-title{padding:20px;font-size:13px;color:var(--muted);font-weight:700}.match-row{display:flex;width:100%;text-align:left;background:transparent;border-bottom:1px solid var(--line);padding:15px;align-items:center;gap:12px;color:var(--ink)}.match-row.active{background:var(--redlight)}.avatar{width:52px;height:52px;flex-shrink:0;border-radius:50%;background:#d9bcaa;display:grid;place-items:center;overflow:hidden;color:white;font-weight:700}.avatar img{height:100%;width:100%;object-fit:cover}.match-row .meta{min-width:0;flex:1}.match-row .meta p{white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-size:12px;color:var(--muted);margin-top:4px}.chat{display:flex;flex-direction:column;min-width:0;min-height:0}.chat-head{display:flex;align-items:center;padding:14px 18px;border-bottom:1px solid var(--line);gap:12px}.chat-head .avatar{width:42px;height:42px}.chat-head .chat-name{flex:1}.chat-head .btn{font-size:12px;min-height:0;padding:9px}.chat-body{flex:1;min-height:0;overflow:auto;display:flex;flex-direction:column;gap:10px;padding:22px}.chat-body .starter{color:var(--muted);text-align:center;font-size:13px;padding:16px 5px}.bubble{max-width:82%;align-self:flex-start;border-radius:15px 15px 15px 4px;background:#eee7df;padding:11px 14px;font-size:14px;line-height:1.4;overflow-wrap:anywhere;white-space:pre-wrap}.bubble.mine{align-self:flex-end;color:white;background:var(--red);border-radius:15px 15px 4px 15px}.bubble time{display:block;font-size:10px;opacity:.65;margin-top:4px;text-align:right}.chat-form{padding:14px;display:flex;gap:8px;border-top:1px solid var(--line)}.chat-form .input{min-width:0;flex:1}.chat-form .btn{padding:0 15px}.back-chat{display:none}.chat-placeholder{margin:auto;text-align:center;padding:25px;color:var(--muted)}.my-profile{max-width:560px;margin:auto}.my-profile .btn{margin-top:14px}.dialog-bg{position:fixed;inset:0;background:#2b211b77;z-index:40;display:grid;place-items:center;padding:24px}.dialog{background:var(--paper);border-radius:24px;padding:29px;text-align:center;max-width:400px;width:100%;box-shadow:var(--shadow)}.dialog .avatar{width:86px;height:86px;margin:0 auto 17px}.dialog h2{margin-bottom:10px}.dialog p{color:var(--muted);margin-bottom:23px}.dialog .btn+.btn{margin-top:8px}.toast{position:fixed;left:50%;bottom:90px;transform:translateX(-50%);background:var(--ink);color:white;border-radius:12px;padding:12px 17px;z-index:60;max-width:90%;font-size:13px;box-shadow:var(--shadow)}.loading{text-align:center;padding:60px;color:var(--muted)}.footer-note{text-align:center;color:var(--muted);font-size:11px;margin-top:23px}.brand-mobile{display:none}
@media(max-width:760px){.auth{display:block}.auth-side{padding:26px 24px 20px;min-height:0}.auth-side .logo{font-size:32px}.auth-illustration{display:none}.auth-copy{margin-top:32px}.auth-copy h1{font-size:36px;max-width:360px}.auth-copy p{font-size:14px;margin-top:10px}.auth-main{padding:28px 24px 40px}.auth-box h2{font-size:28px}.auth-box>p{margin-bottom:16px}.tabs{margin:14px 0 20px}.top{height:62px;padding:0 19px}.nav{position:fixed;bottom:0;left:0;right:0;z-index:20;background:var(--paper);border-top:1px solid var(--line);padding:5px 14px calc(5px + env(safe-area-inset-bottom));justify-content:space-around}.nav button{flex:1;flex-direction:column;gap:4px;font-size:11px;padding:8px 5px}.nav svg{width:23px;height:23px}.app{padding:24px 16px 100px}.app-heading{margin-bottom:19px}.app-heading h1{font-size:31px}.discover-layout{display:block;max-width:480px;margin:auto}.side-info{display:none}.profile-photo{height:clamp(235px,36vh,330px)}.profile-body{padding:19px}.person-title h2{font-size:28px}.food-profile{margin-top:17px}.setup{padding:24px 19px 110px}.setup h1{font-size:32px}.setup-footer{padding-left:19px;padding-right:19px}.match-layout{display:block;min-height:0;height:auto;border-radius:15px}.match-list{border:0}.chat{display:none}.match-layout.open .match-list{display:none}.match-layout.open .chat{display:flex;height:calc(100dvh - 224px);min-height:300px}.back-chat{display:block;background:transparent;color:var(--red);font-size:24px;padding:5px}.chat-head{padding:10px}.chat-body{padding:15px}.chat-head .btn{padding:7px;font-size:11px}.app-heading .small{display:none}.grid2{gap:10px}.compat{font-size:11px}}@media(max-width:350px){.grid2{grid-template-columns:1fr}.person-title{flex-wrap:wrap}.setup .photos{gap:6px}.chat-head .avatar{display:none}}

/* FoodDate identity — crisp typography, white space, one signature red. */
:root{--bg:#fff;--paper:#fff;--ink:#171717;--muted:#686868;--line:#e5e5e5;--red:#d92539;--redlight:#fff0f2;--green:#176443;--greenlight:#edf7f0;--shadow:none;--r:10px}
body{font-family:Helvetica,Arial,sans-serif}h1,h2,h3{letter-spacing:-.035em;font-weight:700}.eyebrow{letter-spacing:.03em;color:var(--muted);font-size:12px;text-transform:none;font-weight:500}.logo{font-family:Helvetica,Arial,sans-serif;font-weight:800;letter-spacing:-.075em;color:var(--ink);font-size:32px}.logo .brand-dot{color:var(--red)}
.auth{min-height:100dvh;display:grid;grid-template-columns:1fr;place-items:center;background:white}.auth-main{padding:48px 24px;width:100%;display:grid;place-items:center}.auth-box{max-width:368px;width:100%}.auth-brand{text-align:center;margin-bottom:42px}.auth-brand .logo{font-size:68px;display:inline-block}.auth-brand p{font-size:16px;color:var(--muted);margin-top:9px;letter-spacing:0}.auth-box .tabs{margin:0 0 26px}.auth-box .field{gap:8px;margin-bottom:16px}.auth-box .auth-note{margin:18px 0 0;font-size:11px;line-height:1.5}.auth-box .btn.secondary{border-color:var(--line)}
.tabs{background:transparent;padding:0;gap:0;border-radius:0;border-bottom:1px solid var(--line);margin:18px 0 24px}.tabs button{background:transparent;border-bottom:2px solid transparent;border-radius:0;color:var(--muted);padding:14px 5px;font-weight:600}.tabs button.active{background:transparent;border-color:var(--red);color:var(--red);box-shadow:none}
.btn{border-radius:7px;min-height:52px;font-weight:600}@media(hover:hover) and (pointer:fine){.btn:hover:not(:disabled){filter:brightness(.96)}}.btn.secondary{background:#fff;border:1px solid #d9d9d9}.btn.ghost{background:transparent}.field label,.field-label{font-weight:600;font-size:13px}.field input,.field select,.field textarea,.input{border-radius:7px;padding:14px;background:#fff;min-height:52px}.field input::placeholder,.input::placeholder{color:#989898}.notice{border-radius:7px}
.top{height:68px;background:#fff;padding:0 max(28px,calc((100vw - 1080px)/2));display:grid;grid-template-columns:1fr auto 1fr;gap:20px}.top .logo{font-size:32px;justify-self:start}.top>.btn,.top>span:last-child:not(.logo){justify-self:end}.top>.btn{grid-column:3}.nav{gap:24px;height:100%;align-items:stretch}.nav button{padding:0 4px;border-radius:0;border-bottom:2px solid transparent;font-size:14px;font-weight:500;gap:8px}.nav button.active{background:none;border-bottom-color:var(--red);color:var(--red);font-weight:600}
.setup{max-width:660px;padding-top:40px}.setup h1{font-size:36px;line-height:1.1}.setup .intro{font-size:14px}.progress{gap:4px;margin-bottom:34px}.progress i{height:3px;border-radius:0}.setup-footer-inner{max-width:612px}.photo-slot{background:#fafafa;border-color:#d4d4d4;border-radius:8px}.choice button{border-radius:7px}.choice button.selected{border-color:var(--red);color:var(--red);background:var(--redlight)}.food-section{padding:22px 0}.food-section h3{font-size:16px;letter-spacing:0}.chip{border-radius:5px;border-color:#e0e0e0;background:#fff;font-size:14px;padding:10px 12px}.chip.like{background:#f2f8f4;border-color:#cbe2d3;color:var(--green);font-weight:500}.chip.dislike{background:#fff3f4;border-color:#f1cbd0;color:#ab2734;font-weight:500}.food-profile .chip.shared{background:var(--green);border-color:var(--green);color:white;outline:none}.food-profile .chip{font-size:13px;padding:8px 11px}
.app{max-width:1080px;padding:36px 24px 80px}.app-heading{max-width:900px;margin:0 auto 24px;align-items:center}.app-heading h1{font-size:32px}.discover-layout{display:block;max-width:900px;margin:auto}.profile-card{display:grid;grid-template-columns:minmax(0,0.92fr) minmax(0,1.08fr);border:1px solid var(--line);border-radius:10px;box-shadow:none;overflow:hidden}.profile-photo{height:100%;min-height:410px;background:#ededed}.profile-photo img{object-position:center 40%}.avatar-fallback{color:#a0a0a0}.profile-body{padding:30px;min-width:0}.person-title{display:flex;align-items:start;flex-wrap:wrap;gap:12px}.person-title h2{font-size:33px;line-height:1.1}.location{font-size:13px;line-height:1.4}.compat{background:var(--greenlight);color:var(--green);border-radius:5px;padding:7px 9px;font-weight:600}.food-profile{margin-top:24px}.food-profile h3{font-size:14px;color:var(--ink);font-weight:600;margin-bottom:11px}.pay{font-size:13px;margin-top:24px;padding-top:17px}.swipe-actions{margin-top:12px;gap:10px}.swipe-actions .btn{border-radius:7px;font-size:15px;min-height:55px}.swipe-actions .btn.secondary{color:var(--ink)}.footer-note{font-size:12px;margin-top:14px}.empty,.match-layout,.dialog{border-radius:10px}.match-layout{max-width:900px;margin:auto;box-shadow:none}.match-row.active{background:var(--redlight)}.avatar{background:#efefef;color:#888}.bubble{background:#f1f1f1}.bubble.mine{background:var(--red)}.my-profile{max-width:948px}.dialog-bg{background:#0006}.toast{border-radius:7px}
@media(max-width:760px){.auth-main{padding:44px 25px}.auth-brand{margin-bottom:35px}.auth-brand .logo{font-size:60px}.top{height:62px;padding:0 20px;grid-template-columns:1fr auto;gap:12px}.top>.btn{grid-column:2}.top .logo{font-size:29px}.nav{height:auto;gap:0;border-top:1px solid var(--line);padding:0 14px env(safe-area-inset-bottom)}.nav button{padding:10px 5px 9px;border-bottom:0;border-top:2px solid transparent;gap:5px;font-size:11px}.nav button.active{border-top-color:var(--red);border-bottom:0}.app{padding:23px 16px 104px}.app-heading{margin-bottom:18px}.app-heading h1{font-size:28px}.discover-layout{max-width:480px}.profile-card{display:block}.profile-photo{height:clamp(240px,37dvh,340px);min-height:0}.profile-body{padding:19px}.person-title h2{font-size:29px}.food-profile{margin-top:20px}.pay{margin-top:19px}.swipe-actions .btn{min-height:51px}.setup{padding:26px 20px 110px}.setup h1{font-size:32px}.my-profile{max-width:512px}.match-layout.open .chat{height:calc(100dvh - 192px)}.auth-box .auth-note{font-size:11px}}
@media(max-width:350px){.auth-brand .logo{font-size:52px}.person-title{gap:7px}}
.food-textarea{resize:vertical;min-height:170px;line-height:1.6}.food-textarea::placeholder{color:#989898}.food-description{font-size:17px;line-height:1.55;white-space:pre-wrap;overflow-wrap:anywhere}

/* Refined layout and photo gallery */
:root{--red:#d92539;--line:#e7e7e7;--muted:#707070;--r:12px}
body{overflow-x:hidden} .top{height:72px} .app{max-width:1000px;padding-top:32px}.app-heading,.discover-layout,.match-layout{max-width:850px}.app-heading{margin-bottom:20px}.app-heading h1{font-size:29px;letter-spacing:-.04em}.nav button{min-height:48px}.nav button:hover{color:var(--ink)}
.profile-card{grid-template-columns:minmax(0,1fr) minmax(0,1fr);border-radius:12px;touch-action:pan-y;isolation:isolate}.profile-photo{height:100%;min-height:440px;display:block;background:#eeeeee;touch-action:pan-y;user-select:none;-webkit-user-select:none;overflow:hidden;cursor:grab}.profile-photo:active{cursor:grabbing}.photo-track{display:flex;position:absolute;inset:0;will-change:transform;transition:transform .28s cubic-bezier(.22,.75,.25,1)}.photo-track.dragging{transition:none}.photo-slide{position:relative;flex:0 0 100%;min-width:0;height:100%;display:grid;place-items:center;overflow:hidden}.profile-photo img{position:absolute;inset:0;object-position:center 40%;pointer-events:none;user-select:none;-webkit-user-drag:none}.photo-dots{top:0;left:0;right:0;gap:5px;padding:8px 12px 14px;background:linear-gradient(#0006,transparent);z-index:3}.photo-dots button{height:25px;position:relative;background:transparent;flex:1;min-width:0}.photo-dots button:after{content:'';position:absolute;left:0;right:0;top:10px;height:3px;border-radius:2px;background:#ffffff65}.photo-dots button.on:after{background:white}.photo-arrow{display:grid;place-items:center;top:50%;transform:translateY(-50%);height:40px;width:40px;background:#ffffffed;color:#171717;box-shadow:0 1px 5px #0001;z-index:3;transition:opacity .15s}.photo-arrow svg{width:20px;height:20px;stroke:currentColor;fill:none;stroke-width:1.8;stroke-linecap:round;stroke-linejoin:round}.photo-arrow[disabled]{visibility:hidden;pointer-events:none}.photo-arrow.prev{left:12px}.photo-arrow.next{right:12px}.photo-count{position:absolute;right:12px;bottom:12px;background:#0008;color:#fff;padding:6px 9px;border-radius:20px;font-size:12px;line-height:1.2;font-variant-numeric:tabular-nums;z-index:3;pointer-events:none}.profile-body{padding:28px;display:flex;flex-direction:column;justify-content:center;gap:0;min-height:0}.person-title h2{font-size:35px}.location{margin-top:7px}.food-profile{margin-top:0;padding:20px 0;border-top:1px solid var(--line)}.person-title{padding-bottom:23px}.food-profile h3{font-size:12px;font-weight:600;color:var(--muted);letter-spacing:0;margin-bottom:8px}.food-description{font-size:17px;line-height:1.5;white-space:pre-wrap;overflow-wrap:anywhere}.pay{margin-top:0;padding:17px 0 0;font-size:13px;line-height:1.4}.pay+.pay{margin-top:17px}.swipe-actions{margin:14px 0 0;gap:10px}.swipe-actions .btn{min-height:56px;display:flex;align-items:center;justify-content:center;gap:9px}.swipe-actions svg{width:21px;height:21px;stroke:currentColor;fill:none;stroke-width:1.8;stroke-linecap:round;stroke-linejoin:round}@media(hover:hover) and (pointer:fine){.swipe-actions .secondary:hover{background:#f5f5f5}}.footer-note{margin-top:12px}.my-profile{max-width:898px}.profile-page-actions{display:grid;grid-template-columns:1fr 1fr;gap:10px;margin-top:14px}.profile-page-actions .btn{margin:0}.food-textarea{min-height:130px;line-height:1.55}.field textarea{resize:vertical}.field input,.field textarea,.field select{font-size:16px}.setup .intro{margin-bottom:25px}.setup .field label{font-size:14px}.photo-slot{border-radius:10px}.chat-head .btn.ghost{color:var(--muted)}.chat-head .btn.ghost:hover{color:var(--red)}.chat-form .btn svg{width:21px;height:21px;stroke:currentColor;fill:none;stroke-width:1.7;stroke-linecap:round;stroke-linejoin:round}.empty{padding:42px 24px}.swipe-stamp{pointer-events:none}
@media(max-width:760px){.top{height:60px;padding:0 18px}.top .logo{font-size:31px}.nav{padding:0 10px env(safe-area-inset-bottom);height:calc(62px + env(safe-area-inset-bottom));align-items:stretch}.nav button{min-height:60px}.app{padding:19px 16px calc(86px + env(safe-area-inset-bottom))}.app-heading{margin-bottom:14px}.app-heading h1{font-size:27px}.discover-layout,.my-profile{max-width:480px}.profile-card{display:block;border-radius:12px}.profile-photo{height:clamp(260px,45dvh,420px);min-height:0}.profile-body{padding:19px}.person-title{padding-bottom:18px}.person-title h2{font-size:29px}.food-profile{padding:15px 0;margin:0}.food-description{font-size:16px}.pay{padding-top:14px;margin:0}.photo-arrow{height:36px;width:36px}.swipe-actions{position:fixed;left:0;right:0;bottom:calc(62px + env(safe-area-inset-bottom));margin:0;padding:10px max(16px,calc((100vw - 480px)/2));background:#fff;border-top:1px solid var(--line);z-index:15}.swipe-actions .btn{min-height:50px}.discover-page.has-candidate{padding-bottom:calc(158px + env(safe-area-inset-bottom))}.footer-note{display:none}.setup{padding:25px 20px 118px}.setup h1{font-size:31px}.setup-footer{padding:12px 20px calc(12px + env(safe-area-inset-bottom))}.match-layout.open .chat{height:calc(100dvh - 175px - env(safe-area-inset-bottom));min-height:260px}.chat-head{gap:8px}.chat-head .chat-name{min-width:0}.chat-form{padding:10px}.chat-form .input{font-size:16px}.toast{bottom:calc(145px + env(safe-area-inset-bottom))}}
@media(prefers-reduced-motion:reduce){.photo-track,.profile-card{transition:none!important}}


.logo{letter-spacing:-.055em;color:#d92539}.settings{max-width:620px;margin:auto}.settings-group{margin:26px 0}.settings-group h2{font-size:13px;letter-spacing:0;color:var(--muted);font-weight:600;margin-bottom:8px}.setting-row{display:flex;justify-content:space-between;align-items:center;gap:12px;text-align:left;background:#fff;width:100%;padding:17px 2px;min-height:54px;border-bottom:1px solid var(--line);color:var(--ink);font-size:15px}.setting-row:hover{color:var(--red)}.setting-row.danger{color:var(--red)}.setting-row span:last-child{color:var(--muted)}.safety-link{font-size:13px;font-weight:600;background:transparent;color:var(--muted);padding:10px 4px}.legal-links{display:flex;justify-content:center;flex-wrap:wrap;gap:12px;margin-top:16px}.consent{display:flex;align-items:flex-start;gap:9px;font-size:13px;line-height:1.5;margin:15px 0}.consent input{width:18px;height:18px;flex:none;accent-color:var(--red)}.dialog{max-height:85dvh;overflow:auto;text-align:left}.dialog .btn{margin-top:8px}.dialog h2{margin-bottom:12px}.dialog p{margin:8px 0}.dialog select,.dialog textarea{width:100%;padding:12px;border:1px solid var(--line);border-radius:8px;background:#fff;color:var(--ink)}.dialog textarea{min-height:90px;resize:vertical}.chat-head .safety-link{white-space:nowrap}.settings .muted{line-height:1.5}

.meetup-toolbar{padding:10px 16px;border-top:1px solid var(--line);display:flex;align-items:center;justify-content:space-between;gap:10px;background:var(--paper)}.meetup-toolbar button{display:inline-flex;align-items:center;gap:8px;color:var(--red);background:transparent;font-weight:700;font-size:13px;padding:7px 0}.meetup-toolbar svg,.meetup-card svg{width:19px;height:19px;fill:none;stroke:currentColor;stroke-width:1.7;stroke-linecap:round;stroke-linejoin:round}.meetup-card{border:1px solid var(--line);border-radius:12px;background:var(--paper);align-self:flex-start;width:min(100%,380px);overflow:hidden;color:var(--ink);flex-shrink:0}.meetup-card.mine{align-self:flex-end}.meetup-card-head{display:flex;justify-content:space-between;align-items:center;gap:10px;padding:13px 15px;border-bottom:1px solid var(--line);font-size:13px;font-weight:700}.meetup-card-head span:first-child{display:flex;align-items:center;gap:7px}.meetup-state{font-size:11px;font-weight:700;color:var(--muted);background:#f2f2f2;border-radius:5px;padding:5px 7px;text-align:center}.meetup-state.pending{color:#80500e;background:#fff2d9}.meetup-state.accepted{color:#236243;background:#e9f5ed}.meetup-details{padding:15px;display:grid;gap:13px}.meetup-details div{display:grid;gap:4px;overflow-wrap:anywhere}.meetup-details small{font-size:11px;color:var(--muted)}.meetup-details strong{font-size:15px;line-height:1.3;white-space:pre-wrap}.meetup-details p{font-size:12px;color:var(--muted);line-height:1.4}.meetup-actions{padding:0 15px 14px;display:flex;flex-wrap:wrap;gap:8px}.meetup-actions button{flex:1;min-height:40px;padding:9px;font-size:12px}.meetup-card time{display:block;padding:0 15px 12px;font-size:10px;color:var(--muted);text-align:right}.meetup-form-note{font-size:12px;color:var(--muted);margin-bottom:15px}.meetup-toolbar .small{font-size:11px}.meetup-form input{min-width:0}.meetup-form .grid2{grid-template-columns:minmax(0,1fr) minmax(0,1fr)}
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
.app{max-width:1008px;padding:30px 24px 64px}.app-heading,.discover-layout,.match-layout{max-width:960px}.app-heading{margin-bottom:20px}.app-heading h1{font-size:26px;line-height:1.2}.discover-layout{max-width:960px}.profile-card{display:grid;grid-template-columns:minmax(0, .93fr) minmax(0, 1fr);gap:38px;border:0;border-radius:0;overflow:visible;align-items:start;box-shadow:none;background:transparent}.profile-visual{min-width:0;touch-action:pan-y;position:relative}.profile-photo{height:auto;min-height:0;aspect-ratio:4/4.65;border-radius:14px;background:#f1f0ef;overflow:hidden;isolation:isolate}.profile-photo img{object-position:center 42%}.photo-track{position:absolute}.photo-slide{background:#f1f0ef}.avatar-fallback{display:flex;align-items:center;justify-content:center;flex-direction:column;gap:9px;font-weight:500;color:#747078;font-size:13px;inset:0;position:absolute}.avatar-fallback svg{height:34px;width:34px;stroke:currentColor;fill:none;stroke-width:1.4}.gallery-nav{display:flex;align-items:center;justify-content:space-between;gap:10px;margin-top:8px;min-height:42px}.gallery-nav .photo-arrow{position:static;transform:none;width:42px;height:42px;border:1px solid var(--line);background:#fff;box-shadow:none;border-radius:9px;display:grid;place-items:center;min-height:0;padding:0;visibility:visible}.gallery-nav .photo-arrow[disabled]{visibility:visible;opacity:.3;pointer-events:none}@media(hover:hover) and (pointer:fine){.gallery-nav .photo-arrow:hover:not(:disabled){background:#f5f5f6}}.gallery-nav .photo-arrow svg{width:18px;height:18px}.gallery-nav .photo-dots{position:static;display:flex;justify-content:center;gap:3px;flex:1;padding:0;background:none;z-index:auto}.gallery-nav .photo-dots button,.gallery-nav .photo-dots button.on{width:28px;height:38px;flex:0 0 28px;min-height:0;padding:0;border:0;background:transparent;box-shadow:none;border-radius:0;position:relative}.gallery-nav .photo-dots button:after{left:4px;right:4px;top:17px;height:4px;background:#d7d7dc;border-radius:4px}.gallery-nav .photo-dots button.on:after{background:var(--red)}.sr-only{position:absolute;width:1px;height:1px;padding:0;margin:-1px;overflow:hidden;clip:rect(0,0,0,0);white-space:nowrap;border:0}
.profile-body{padding:5px 0 0;display:block;min-width:0;min-height:0}.person-title{padding:0 0 24px;gap:12px;flex-wrap:nowrap;align-items:flex-start}.person-title h2{font-size:38px;line-height:1.12;font-weight:700;overflow-wrap:anywhere}.location{font-size:13px;margin-top:8px;display:flex;align-items:center;gap:5px;flex-wrap:wrap;line-height:1.4}.location svg{width:15px;height:15px}.profile-options{flex:none;width:42px;height:42px;padding:0;background:#f5f5f6;border:1px solid #eeeef0;border-radius:50%;display:grid;place-items:center;color:var(--ink)}@media(hover:hover) and (pointer:fine){.profile-options:hover{background:#eaeaec}}.profile-options svg{width:21px;height:21px;fill:currentColor}.food-profile{border-top:1px solid var(--line);padding:21px 0;margin:0}.food-profile h3{font-size:13px;font-weight:600;color:var(--muted);margin-bottom:8px;letter-spacing:0}.food-description{font-size:17px;line-height:1.5;letter-spacing:-.012em}.pay{margin:0;padding:17px 0;border-top:1px solid var(--line);font-size:13px;align-items:flex-start}.pay strong{font-weight:600}.pay+.pay{margin:0}.swipe-actions{max-width:100%;margin:18px 0 0;gap:10px;display:grid;grid-template-columns:1fr 1fr}.swipe-actions .btn{min-height:48px;border-radius:10px;font-size:14px;line-height:1.2;padding:10px 14px}.swipe-actions svg{width:19px;height:19px}.swipe-actions .secondary{color:var(--ink)}.my-profile{max-width:1008px}.profile-page-actions{margin-top:20px;max-width:100%;grid-template-columns:1fr 1fr}.empty{padding:48px 22px;border:1px solid var(--line);border-radius:14px}.empty .big{font-size:32px;color:var(--red)}.empty h2{font-size:23px}.auth-box{max-width:360px}.auth-brand .logo{font-size:48px}.auth-brand{margin-bottom:30px}.auth-brand p{font-size:15px}.tabs{margin:12px 0 21px}.tabs button{font-size:14px;min-height:42px}.auth-note{font-size:12px;line-height:1.45}.legal-links{gap:14px;margin-top:10px}.legal-links .safety-link{font-size:12px;padding:8px 0}.setup{max-width:600px;padding-top:28px}.setup h1{font-size:30px}.setup .intro{margin-bottom:22px}.setup-footer-inner{max-width:552px}.setup-footer{padding-top:10px;padding-bottom:calc(10px + env(safe-area-inset-bottom))}.progress{margin-bottom:26px}.photo-slot{border-radius:10px}.settings{max-width:640px}.settings-group h2{font-size:12px;margin-bottom:5px}.setting-row{min-height:49px;padding:13px 0;font-size:14px}.match-layout{grid-template-columns:280px minmax(0,1fr);height:min(72vh,730px);min-height:480px;border-radius:14px}.match-list-title{padding:15px 16px;font-size:12px}.match-row{padding:12px 14px;gap:10px}.avatar{position:relative;width:44px;height:44px;background:#f0eff1;color:#66636a;display:grid;place-items:center}.avatar img{position:absolute;inset:0;width:100%;height:100%}.chat-head{padding:12px 16px}.chat-head .safety-link{min-height:42px;padding:8px;font-size:12px}.chat-body{padding:18px;gap:9px}.bubble{font-size:14px;padding:10px 13px}.chat-form{padding:10px 12px}.chat-form .btn{min-width:46px;padding:0}.meetup-toolbar{padding:6px 13px}.meetup-toolbar button{min-height:38px;font-size:13px}.meetup-toolbar .small{display:none}.meetup-card{border-radius:12px}.meetup-card-head{padding:12px 14px}.dialog{border-radius:16px;padding:24px;box-shadow:0 16px 60px #0002}.dialog h2{font-size:24px;line-height:1.2}.dialog p{font-size:14px}.dialog .btn{min-height:44px}.consent .safety-link{min-height:0;padding:0}.swipe-stamp{top:18px;font-size:23px}
@media(min-width:761px){.discover-page.has-candidate .swipe-actions,.my-profile .profile-page-actions{max-width:calc((100% - 38px) / 1.93);margin-left:auto;margin-top:-42px;position:relative;z-index:1}.discover-page.has-candidate .profile-body,.my-profile .profile-body{padding-bottom:62px}.discover-page.has-candidate .swipe-actions .btn,.my-profile .profile-page-actions .btn{min-height:46px}.discover-page.has-candidate .profile-card,.my-profile .profile-card{min-height:0}}
@media(max-width:760px){.top{height:58px;padding-inline:18px;gap:10px}.top .logo{font-size:27px}.nav{height:calc(60px + env(safe-area-inset-bottom));padding:0 12px env(safe-area-inset-bottom);gap:0}.nav button{min-height:0;gap:4px;font-size:11px;padding:7px 3px}.nav svg{width:22px;height:22px}.app{padding:18px 16px calc(84px + env(safe-area-inset-bottom));max-width:520px}.app-heading{margin-bottom:14px}.app-heading h1{font-size:23px}.profile-card{display:block;overflow:visible}.profile-photo{aspect-ratio:4/4.1;height:auto;max-height:49dvh;min-height:235px;border-radius:12px}.gallery-nav{margin-top:5px;min-height:38px}.gallery-nav .photo-arrow{width:38px;height:38px}.profile-body{padding:14px 1px 0}.person-title{padding-bottom:16px}.person-title h2{font-size:30px}.location{margin-top:6px;font-size:12px}.food-profile{padding:16px 0}.food-description{font-size:16px}.food-profile h3{font-size:12px;margin-bottom:6px}.pay{padding:14px 0;font-size:12px}.profile-options{width:40px;height:40px}.swipe-actions{position:fixed;bottom:calc(60px + env(safe-area-inset-bottom));left:0;right:0;margin:0;padding:9px max(16px,calc((100vw - 488px)/2));border-top:1px solid var(--line);background:#fff;z-index:15;gap:9px}.swipe-actions .btn{min-height:46px}.discover-page.has-candidate{padding-bottom:calc(145px + env(safe-area-inset-bottom))}.my-profile .profile-page-actions{margin-top:12px}.auth-main{padding:30px 24px}.auth-brand .logo{font-size:45px}.setup{padding:24px 18px 108px}.setup h1{font-size:28px}.setup-footer{padding-inline:18px}.match-layout{display:block;min-height:0;height:auto;max-width:100%}.match-layout.open .chat{height:calc(100dvh - 155px - env(safe-area-inset-bottom));min-height:240px}.match-layout.open{border-radius:12px}.chat-head{padding:9px 11px}.chat-body{padding:12px}.chat-form{padding:9px}.dialog-bg{padding:15px}.dialog{padding:20px}.meetup-form .grid2{gap:8px}}
@media(max-width:350px){.profile-photo{min-height:205px}.person-title h2{font-size:27px}.nav button{font-size:10px}.meetup-form .grid2{grid-template-columns:1fr}.profile-body .pay{gap:8px}.auth-main{padding-inline:19px}}

@media(min-width:761px){.discover-page.has-candidate .swipe-actions,.my-profile .profile-page-actions{max-width:none;margin:20px 0 0;position:static}.discover-page.has-candidate .profile-body,.my-profile .profile-body{padding-bottom:0}.profile-body{align-self:center}}.gallery-nav .photo-count.sr-only{padding:0;bottom:auto;right:auto;background:none;color:inherit}.profile-body .swipe-actions .btn{width:100%}.profile-visual:focus-visible{outline:2px solid var(--red);outline-offset:4px;border-radius:14px}
@media(min-width:761px){.profile-photo{aspect-ratio:4/4.25;max-height:470px}.profile-body{padding-top:0}.person-title{padding-bottom:20px}.food-profile{padding:19px 0}}@media(max-width:760px){.profile-photo{max-height:33dvh;min-height:205px}.profile-body{padding-top:10px}.person-title{padding-bottom:13px}.food-profile{padding:12px 0}.pay{padding:12px 0}.gallery-nav{margin-top:4px}.discover-page .app-heading{margin-bottom:12px}}

.single-setup{max-width:560px;padding:32px 24px 48px}.single-setup .setup-header{align-items:center;gap:12px;margin-bottom:26px}.single-setup .setup-header h1{margin:0;line-height:1.15;font-size:30px}.single-setup .setup-header .btn{flex:none}.setup-section{margin:0 0 26px;padding:0 0 26px;border-bottom:1px solid var(--line)}.setup-section h2{font-size:19px;line-height:1.3;letter-spacing:-.02em;font-weight:700;margin:0 0 18px}.setup-section .choice:last-child,.setup-section .field:last-child{margin-bottom:0}.setup-section .photos{margin-bottom:18px}.single-setup .setup-submit{margin-top:4px}.single-setup .notice:empty{display:none}@media(max-width:760px){.single-setup{padding:24px 18px calc(32px + env(safe-area-inset-bottom))}.single-setup .setup-header h1{font-size:26px}.single-setup .setup-header{margin-bottom:24px}.setup-section{margin-bottom:22px;padding-bottom:22px}}
/* Consistent 4px spacing system across the entire application. */
:root{--space-1:4px;--space-2:8px;--space-3:12px;--space-4:16px;--space-5:20px;--space-6:24px;--space-8:32px;--space-10:40px;--gutter:24px;--header-height:72px;--nav-height:60px;--action-height:48px;--content-width:960px}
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
.photo-slot .remove{top:8px;right:8px}
.choice{gap:var(--space-2);margin:0 0 var(--space-4)}
.choice button{padding:12px 16px;min-height:44px;line-height:1.25}
.setup-section .choice:last-child,.setup-section .field:last-child{margin-bottom:0}
.consent{margin:0 0 var(--space-6);gap:var(--space-3);line-height:1.5}
.single-setup .setup-submit{margin:0}
.single-setup .setup-submit+.btn{margin-top:var(--space-3)}
.profile-card{gap:var(--space-8)}
.profile-body{align-self:start;padding:0}
.person-title{gap:var(--space-3);padding:0 0 var(--space-5)}
.location{margin-top:var(--space-2);gap:var(--space-1)}
.food-profile{padding:var(--space-4) 0;margin:0}
.food-profile h3{margin-bottom:var(--space-2)}
.food-description{line-height:1.5}
.pay{margin:0;padding:var(--space-4) 0;gap:var(--space-3)}
.gallery-nav{margin-top:var(--space-2);gap:var(--space-2);min-height:44px}
.gallery-nav .photo-arrow{width:44px;height:44px}
.gallery-nav .photo-dots{gap:var(--space-1)}
.discover-page.has-candidate .swipe-actions,.my-profile .profile-page-actions{gap:var(--space-3);margin:var(--space-4) 0 0}
.swipe-actions .btn{min-height:var(--action-height);padding:12px 16px}
.empty{padding:var(--space-10) var(--space-6)}
.empty .big{margin-bottom:var(--space-3)}
.empty p{margin:var(--space-3) auto var(--space-6)}
.empty .btn+.btn{margin-top:var(--space-2)}

.settings{max-width:calc(640px + 2 * var(--gutter))}
.settings-group{margin:0 0 var(--space-8)}
.settings-group:last-child{margin-bottom:0}
.settings-group h2{margin:0 0 var(--space-2);line-height:1.5}
.settings-group>p{padding:0 0 var(--space-3);overflow-wrap:anywhere}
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
.dialog{padding:var(--space-6);max-height:calc(100dvh - 2 * var(--gutter));overscroll-behavior:contain}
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
 .gallery-nav .photo-arrow{height:40px;width:40px}
 .discover-page.has-candidate .swipe-actions{bottom:calc(var(--nav-height) + env(safe-area-inset-bottom));margin:0;padding:var(--space-2) max(var(--gutter),calc((100vw - 488px)/2));gap:var(--space-3)}
 .discover-page.has-candidate{padding-bottom:calc(var(--nav-height) + var(--action-height) + 2 * var(--space-2) + var(--space-6) + env(safe-area-inset-bottom))}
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
.launch-icon{position:fixed;inset:0;display:grid;place-items:center;background:#fff}
.quota-link{color:var(--red);background:var(--redlight);border:0;border-radius:24px;padding:10px 13px;font-size:13px;font-weight:600;line-height:1.25}
.pass-card{padding:22px;margin:0 0 20px;background:#fff5ee;border:1px solid #edd4cb;border-radius:20px;text-align:left}
.pass-card .pass-label{color:var(--red);font-weight:700;font-size:14px}
.pass-card h2{font-size:23px;line-height:1.2;margin:8px 0}
.pass-card p{font-size:14px;line-height:1.5;margin:10px 0;color:var(--ink)}
.pass-card button{margin-top:8px}
.pass-card .pass-label{display:flex;align-items:center;gap:7px;font-size:17px}
.pass-card .pass-label .icon{display:inline-flex}
.pass-card .pass-label svg{fill:currentColor;width:20px;height:20px}
.pass-card .plus-meter{background:var(--red);height:8px;border-radius:6px;overflow:hidden;margin-top:20px}
.pass-card .plus-meter span{height:100%;display:block;background:#e7ae98;border-right:2px solid #fff}
.pass-card .plus-scale{display:flex;justify-content:space-between;gap:6px;font-size:12px;margin:7px 0 14px}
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
html{scrollbar-gutter:stable}
.nav{display:grid;grid-template-columns:repeat(4,minmax(0,1fr))}
.nav button,.nav button.active,.nav button:active{font-weight:600;justify-content:center;transform:none;transition:color .15s}
@media(min-width:761px){.nav{width:432px;gap:8px}}
.presence{display:block;font-size:12px;color:var(--muted);margin-top:5px}
.presence.online{color:#26734b}
.location-filter{display:block;color:var(--red);font-weight:600;background:none;padding:6px 0;font-size:13px;text-align:left;overflow-wrap:anywhere}
.secret-likes{display:flex;justify-content:center;gap:12px;margin:22px auto;overflow:hidden;padding:8px}
.secret-likes span{width:88px;height:110px;border-radius:20px;background:radial-gradient(circle at 50% 34%,#d89986 20%,transparent 21%),radial-gradient(ellipse at 50% 110%,#bd655a 46%,#f7dfce 47%);filter:blur(6px)}
.secret-likes span:nth-child(2){filter:blur(6px) hue-rotate(120deg)}
.city-picker{position:relative;min-width:0}
.city-picker:after{content:'';position:absolute;right:18px;top:18px;width:7px;height:7px;border:solid var(--muted);border-width:0 1.5px 1.5px 0;transform:rotate(45deg);pointer-events:none}
.city-picker input{padding-right:42px}
#city-list{position:absolute;z-index:9;left:0;right:0;top:calc(100% + 4px);background:white;border:1px solid var(--line);border-radius:10px;box-shadow:0 8px 22px #0002;max-height:min(220px,32dvh);overflow-y:auto;overscroll-behavior:contain}
#city-list [role=option]{padding:12px 16px;cursor:pointer;overflow-wrap:anywhere}
#city-list [aria-selected=true],#city-list [role=option]:hover{color:var(--red);background:var(--redlight)}
#city-note:empty{display:none}.city-retry{color:var(--red);background:none;font-weight:600}
.filters-title,.filters-footer{display:flex;align-items:center;justify-content:space-between;gap:8px}
.filters-title{margin-bottom:16px}.filters-title h2,.filters-title .btn,.filters-footer .btn{margin:0}
.filter-ages{display:grid;grid-template-columns:1fr 1fr;gap:12px}
.filters-footer{position:sticky;bottom:-1px;background:white;padding:10px 0 0;border-top:1px solid var(--line)}
.dialog:has(#location-form){width:100%;max-width:460px}
#location-form .field{min-width:0;margin-bottom:14px}
#location-form select,#location-form input{min-width:0;width:100%;font-size:16px}
#location-form #city-list{max-height:160px}
@media(max-width:380px){.filters-footer .btn{padding-inline:6px}}
.alert-bell{position:relative;justify-self:end;width:42px;height:42px;border-radius:50%;color:var(--ink);background:transparent;display:grid;place-items:center}
.alert-bell svg{width:23px;height:23px}.alert-bell span{position:absolute;right:0;top:0;min-width:18px;line-height:18px;border-radius:12px;color:white;background:var(--red);font-size:11px;font-weight:700}
#alert-items{max-height:48dvh;overflow:auto;margin-bottom:16px}
#alert-items .alert-item{margin:0;border-radius:0;padding:14px 2px}
.alert-item small{color:var(--muted);text-align:right}
.alert-item i{display:inline-block;width:7px;height:7px;border-radius:50%;background:var(--red);margin-right:6px}
html,body{overscroll-behavior:none}
html{scroll-padding-top:calc(var(--header-height) + 12px)}
#root:has(>.top){padding-top:var(--header-height)}
.top{position:fixed;inset:0 0 auto;z-index:25;background:white;gap:12px}
.header-actions{display:flex;justify-self:end;align-items:center;gap:8px;white-space:nowrap}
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
.dialog{overscroll-behavior:contain;overflow:auto}
.toast{z-index:90}
body select,.dialog select,.field select{appearance:none;-webkit-appearance:none;background:#fff url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='20' height='20' viewBox='0 0 20 20'%3E%3Cpath d='m5 8 5 5 5-5' stroke='%2347444e' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round' fill='none'/%3E%3C/svg%3E") no-repeat right 14px center;padding-right:44px;color:var(--ink);font-size:16px}
input[type=number]{appearance:textfield;-moz-appearance:textfield}
input::-webkit-inner-spin-button,input::-webkit-outer-spin-button{-webkit-appearance:none;margin:0}
.dialog:has(#location-form){border-radius:22px;padding:22px 24px 0;max-width:460px}
.filters-title{margin-bottom:20px}
.filters-title h2{font-size:23px}
.filters-title .btn{display:grid;place-items:center;min-height:36px;width:36px;padding:0;color:var(--ink);background:#f4f4f6;border-radius:50%}
#location-form .city-field{margin-bottom:6px}
#location-form .filter-tip{font-size:13px;color:var(--muted);line-height:1.4;margin:0 0 20px}
.filter-ages label,.filter-group legend,#location-form .city-field label{font-size:14px;font-weight:600;color:var(--ink)}
.filter-ages label{display:grid;gap:8px;min-width:0}
.filter-ages input{padding:11px 14px;min-height:46px;font-weight:400;background:white;color:var(--ink);border:1px solid #dedee3;border-radius:10px}
.filter-group{border:none;margin:22px 0 0;padding:0;min-width:0}
.filter-group legend{padding:0;margin-bottom:9px}
.filter-group>div{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:8px}
.filter-group:first-of-type>div{grid-template-columns:1.4fr 1fr 1fr}
.filter-group label{display:block;position:relative;cursor:pointer;min-width:0}
#location-form .filter-group input{position:absolute;opacity:0;inset:0;height:100%;cursor:pointer;margin:0}
.filter-group span{display:grid;place-items:center;min-height:44px;height:100%;text-align:center;padding:8px 5px;border-radius:11px;border:1px solid #dedee3;font-size:14px;line-height:1.2}
.filter-group input:checked+span{color:#bd1230;background:#fff1f4;border-color:var(--red);font-weight:600}
.filter-group input:focus-visible+span{outline:2px solid var(--ink);outline-offset:1px}
.filters-footer{margin-top:22px;padding:16px 0;bottom:0;gap:12px}
.filters-footer .btn{flex:1;margin:0;padding-inline:6px}
.filters-footer .btn.ghost{color:var(--muted)}
@media(max-width:480px){.dialog:has(#location-form){padding:18px 18px 0}.filter-group span{font-size:13px}}
html:not(.native-app) :is(button,a,[role=button],[role=option],label,[data-action]){
 -webkit-tap-highlight-color:transparent;touch-action:manipulation;transition:none
}
html:not(.native-app) .nav button{transition:none}
</style>
</head><body><div id="root"><div class="launch-icon"><img src="favicon.svg" width="112" height="112" alt="FoodDate"></div></div><div id="overlay"></div><div id="toast" hidden class="toast" role="status"></div>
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

const ico={settings:'<path d="M12.22 2h-.44a2 2 0 0 0-2 2v.18a2 2 0 0 1-1 1.73l-.43.25a2 2 0 0 1-2 0l-.15-.08a2 2 0 0 0-2.73.73l-.22.38a2 2 0 0 0 .73 2.73l.15.09a2 2 0 0 1 1 1.73v.51a2 2 0 0 1-1 1.74l-.15.09a2 2 0 0 0-.73 2.73l.22.38a2 2 0 0 0 2.73.73l.15-.08a2 2 0 0 1 2 0l.43.25a2 2 0 0 1 1 1.73V20a2 2 0 0 0 2 2h.44a2 2 0 0 0 2-2v-.18a2 2 0 0 1 1-1.73l.43-.25a2 2 0 0 1 2 0l.15.08a2 2 0 0 0 2.73-.73l.22-.38a2 2 0 0 0-.73-2.73l-.15-.09a2 2 0 0 1-1-1.74v-.51a2 2 0 0 1 1-1.73l.15-.09a2 2 0 0 0 .73-2.73l-.22-.38a2 2 0 0 0-2.73-.73l-.15.08a2 2 0 0 1-2 0l-.43-.25a2 2 0 0 1-1-1.73V4a2 2 0 0 0-2-2z"/><circle cx="12" cy="12" r="3"/>',pin:'<path d="M20 10c0 5-8 11-8 11S4 15 4 10a8 8 0 1 1 16 0Z"/><circle cx="12" cy="10" r="2.5"/>',discover:'<circle cx="12" cy="12" r="9.4"/><path d="m16 8-2.6 5.4L8 16l2.6-5.4z"/>',filters:'<path d="M3 7h4m4 0h10M3 17h10m4 0h4"/><circle cx="9" cy="7" r="2"/><circle cx="15" cy="17" r="2"/>',matches:'<path d="M20 11.5a7.5 7.5 0 0 1-7.5 7.5H5l1.8-4A7.5 7.5 0 1 1 20 11.5Z"/><path d="M9 11.5h.01M12.5 11.5h.01M16 11.5h.01"/>',profile:'<circle cx="12" cy="8" r="3.5"/><path d="M5 21v-2a7 7 0 0 1 14 0v2"/>',heart:'<path d="M12 21s-8-4.9-8-11a4.8 4.8 0 0 1 8-3.5A4.8 4.8 0 0 1 20 10c0 6.1-8 11-8 11Z"/>',x:'<path d="m6 6 12 12M18 6 6 18"/>',send:'<path d="m3 11 18-8-8 18-2-8-8-2Z"/><path d="m11 13 10-10"/>'};
const icon=n=>`<span class="icon"><svg viewBox="0 0 24 24" aria-hidden="true">${ico[n]||''}</svg></span>`;
const payLabels={pay:'I like to pay',notpay:'I prefer my date to pay',any:'Doesn’t matter'};
const genderLabels={woman:'Woman',man:'Man',nonbinary:'Non-binary',other:'Other',all:'Everyone'};



let signupOpen=false, credentials={email:'',password:'',consent:false}, setupBusy=false, photoBusy=false;
const blank=()=>({name:'',birthdate:'',gender:'',want:'',country:'',city:'',likes:[],dislikes:[],pay:'',photos:[]});
const countries=["Afghanistan", "Albania", "Algeria", "American Samoa", "Andorra", "Angola", "Anguilla", "Antarctica", "Antigua & Barbuda", "Argentina", "Armenia", "Aruba", "Australia", "Austria", "Azerbaijan", "Åland Islands", "Bahamas", "Bahrain", "Bangladesh", "Barbados", "Belarus", "Belgium", "Belize", "Benin", "Bermuda", "Bhutan", "Bolivia", "Bosnia & Herzegovina", "Botswana", "Bouvet Island", "Brazil", "British Indian Ocean Territory", "British Virgin Islands", "Brunei", "Bulgaria", "Burkina Faso", "Burundi", "Cabo Verde", "Cambodia", "Cameroon", "Canada", "Caribbean Netherlands", "Cayman Islands", "Central African Republic", "Chad", "Chile", "China", "Christmas Island", "Cocos (Keeling) Islands", "Colombia", "Comoros", "Cook Islands", "Costa Rica", "Côte d’Ivoire", "Croatia", "Cuba", "Curaçao", "Cyprus", "Czechia", "Democratic Republic of the Congo", "Denmark", "Djibouti", "Dominica", "Dominican Republic", "Ecuador", "Egypt", "El Salvador", "Equatorial Guinea", "Eritrea", "Estonia", "Eswatini", "Ethiopia", "Falkland Islands", "Faroe Islands", "Fiji", "Finland", "France", "French Guiana", "French Polynesia", "French Southern Territories", "Gabon", "Gambia", "Georgia", "Germany", "Ghana", "Gibraltar", "Greece", "Greenland", "Grenada", "Guadeloupe", "Guam", "Guatemala", "Guernsey", "Guinea", "Guinea-Bissau", "Guyana", "Haiti", "Heard & McDonald Islands", "Honduras", "Hong Kong", "Hungary", "Iceland", "India", "Indonesia", "Iran", "Iraq", "Ireland", "Isle of Man", "Israel", "Italy", "Jamaica", "Japan", "Jersey", "Jordan", "Kazakhstan", "Kenya", "Kiribati", "Kosovo", "Kuwait", "Kyrgyzstan", "Laos", "Latvia", "Lebanon", "Lesotho", "Liberia", "Libya", "Liechtenstein", "Lithuania", "Luxembourg", "Macao", "Madagascar", "Malawi", "Malaysia", "Maldives", "Mali", "Malta", "Marshall Islands", "Martinique", "Mauritania", "Mauritius", "Mayotte", "Mexico", "Micronesia", "Moldova", "Monaco", "Mongolia", "Montenegro", "Montserrat", "Morocco", "Mozambique", "Myanmar", "Namibia", "Nauru", "Nepal", "Netherlands", "New Caledonia", "New Zealand", "Nicaragua", "Niger", "Nigeria", "Niue", "Norfolk Island", "North Korea", "North Macedonia", "Northern Mariana Islands", "Norway", "Oman", "Pakistan", "Palau", "Palestine", "Panama", "Papua New Guinea", "Paraguay", "Peru", "Philippines", "Pitcairn Islands", "Poland", "Portugal", "Puerto Rico", "Qatar", "Republic of the Congo", "Réunion", "Romania", "Russia", "Rwanda", "Samoa", "San Marino", "Saudi Arabia", "São Tomé & Príncipe", "Senegal", "Serbia", "Seychelles", "Sierra Leone", "Singapore", "Sint Maarten", "Slovakia", "Slovenia", "Solomon Islands", "Somalia", "South Africa", "South Georgia & South Sandwich Islands", "South Korea", "South Sudan", "Spain", "Sri Lanka", "St. Barthélemy", "St. Helena", "St. Kitts & Nevis", "St. Lucia", "St. Martin", "St. Pierre & Miquelon", "St. Vincent & Grenadines", "Sudan", "Suriname", "Svalbard & Jan Mayen", "Sweden", "Switzerland", "Syria", "Taiwan", "Tajikistan", "Tanzania", "Thailand", "Timor-Leste", "Togo", "Tokelau", "Tonga", "Trinidad & Tobago", "Tunisia", "Turkmenistan", "Turks & Caicos Islands", "Tuvalu", "Türkiye (Turkey)", "U.S. Outlying Islands", "U.S. Virgin Islands", "Uganda", "Ukraine", "United Arab Emirates", "United Kingdom", "United States", "Uruguay", "Uzbekistan", "Vanuatu", "Vatican City", "Venezuela", "Vietnam", "Wallis & Futuna", "Western Sahara", "Yemen", "Zambia", "Zimbabwe"].filter(c=>!['Antarctica','Bouvet Island','Heard & McDonald Islands','U.S. Outlying Islands'].includes(c));
function toast(t){const el=document.getElementById('toast');el.textContent=t;el.hidden=false;clearTimeout(toastTimer);toastTimer=setTimeout(()=>el.hidden=true,3300)}
function error(t){const n=document.getElementById('notice');if(n)n.textContent=t;else toast(t)}
function avatar(p){return `<div class="avatar">${E(p?.name?.[0]||'?')}${p?.photos?.[0]&&imgURL(p.photos[0])?`<img src="${imgURL(p.photos[0])}" alt="" onerror="this.remove()">`:''}</div>`}
function logo(){return '<span class="logo"><img class="brand-mark" src="favicon.svg" alt="" width="40" height="40"><span class="brand-name">FoodDate</span></span>'}
let alertOwner='',alerts=[],alertRead=new Set(),alertRequest=0,alertLoaded=false;
const alertKey=a=>[a.kind,a.chat,a.event_time].join('/');
const alertTime=t=>new Date(t).toLocaleString([],{weekday:'short',hour:'2-digit',minute:'2-digit'});
function alertText(a){
 if(a.kind==='like')return 'Someone liked you';
 if(a.kind==='message')return 'New message';
 return 'Your date is '+(a.kind==='hour'?'within an hour':'within 24 hours');
}
function bell(){
 const n=alertOwner===user?.id?alerts.filter(a=>!alertRead.has(alertKey(a))).length:0;
 return `<button class="alert-bell" data-action="alerts" aria-label="Notifications${n?', '+n+' unread':''}"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M18 9a6 6 0 0 0-12 0c0 6-2 6-2 8h16c0-2-2-2-2-8M10 21h4"/></svg>${n?'<span>'+(n>9?'9+':n)+'</span>':''}</button>`;
}
function rememberAlerts(){
 try{localStorage.setItem('fooddate-read-'+alertOwner,JSON.stringify([...alertRead].slice(-150)))}catch{}
 const button=root.querySelector('.alert-bell');if(button)button.outerHTML=bell();
}
function clearAlerts(){
 alertRequest++;alertOwner='';alerts=[];alertRead=new Set();alertLoaded=false;
}
async function refreshAlerts(){
 if(!user||!profile||document.hidden)return;
 const owner=user.id;
 if(alertOwner!==owner){
  clearAlerts();alertOwner=owner;
  try{alertRead=new Set(JSON.parse(localStorage.getItem('fooddate-read-'+owner)||'[]'))}catch{}
 }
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
function showAlerts(){
 const items=alerts.map(a=>`<button class="setting-row alert-item" data-action="alert-open" data-value="${E(a.chat||'likes')}"><span>${alertRead.has(alertKey(a))?'':'<i aria-label="Unread"></i>'}${E(alertText(a))}</span><small>${E(alertTime(a.starts||a.event_time))}</small></button>`).join('');
 dialog(`<div class="filters-title"><h2>Notifications</h2><button class="btn ghost" data-action="close-dialog" aria-label="Close notifications">✕</button></div>
 <div id="alert-items">${items||'<p class="muted">No recent notifications.</p>'}</div>
 <p class="small muted">Confirmed dates appear here 24 hours and 1 hour before they start.</p>`);
 alerts.forEach(a=>alertRead.add(alertKey(a)));rememberAlerts();
}
setInterval(()=>{if(user&&profile&&!document.hidden)refreshAlerts()},30000);
document.addEventListener('visibilitychange',()=>{if(!document.hidden)refreshAlerts()});
function top(setup=false){return `<header class="top">${logo()}${setup?'':`<nav class="nav" aria-label="Main navigation">${['discover','likes','matches','settings'].map(n=>`<button aria-current="${page===n?'page':'false'}" class="${page===n?'active':''}" data-action="nav" data-value="${n}">${icon(n==="likes"?"heart":n)}${n[0].toUpperCase()+n.slice(1)}</button>`).join('')}</nav><div class="header-actions">${likeSummary()}${bell()}</div>`}</header>`}
function renderAuth(){root.innerHTML=`<main class="auth"><section class="auth-main"><div class="auth-box"><div class="auth-brand">${logo()}<p>Meet over a meal.</p></div><form id="auth-form"><div class="field"><label for="email">Email address</label><input id="email" name="email" type="email" autocomplete="email" placeholder="Email address" required></div><div class="field"><label for="password">Password</label><div class="password-wrap"><input id="password" name="password" type="password" autocomplete="current-password" placeholder="Password" required><button type="button" data-action="reveal" aria-controls="password" aria-label="Show password" aria-pressed="false">Show</button></div></div><div id="notice" class="notice" role="alert"></div><button class="btn full" type="submit">Log in</button></form><button class="btn secondary full" data-action="start-signup">Create account</button><!--mobile-notice-->${legalLinks()}</div></section></main>`}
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
function cityField(model=draft,filter=false){
 const id=filter?"town":"city";
 return `<div class="field city-field">
 <label for="${id}">${filter?'Start near':'Which city are you closest to?'}</label>
 <div class="city-picker">
 <input id="${id}" type="text" role="combobox" aria-autocomplete="list" aria-controls="city-list" aria-expanded="false" aria-describedby="city-note" autocomplete="off" autocorrect="off" spellcheck="false" maxlength="80" ${filter?"":"required"} value="${E(model.city)}">
 <div id="city-list" role="listbox" aria-label="Cities" hidden></div></div>
 <small class="muted" id="city-note" role="status"></small></div>`;
}
function bindCity(model=draft,scope=root,filter=false){
 const country=filter?null:scope.querySelector('#country'),input=scope.querySelector(filter?'#town':'#city'),list=scope.querySelector('#city-list'),note=scope.querySelector('#city-note');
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
  model.city=input.value=shown[i].name;
  close();note.textContent='';input.blur();
 }
 function suggest(){
  close();if(!ready)return;
  const q=searchName(input.value);
  const matches=q?options.filter(o=>o.key.includes(q)):options;
  shown=q?matches.filter(o=>o.key.startsWith(q)).concat(matches.filter(o=>!o.key.startsWith(q))):options;
  list.innerHTML=shown.map((o,i)=>`<div role="option" id="city-option-${i}" data-index="${i}" aria-selected="false">${E(o.name)}</div>`).join('');
  note.textContent=!shown.length?'No results. Try a nearby city.':'';
  if(shown.length){list.hidden=false;list.scrollTop=0;input.setAttribute('aria-expanded','true')}
 }
 async function load(){
  const region=filter?model.country:country.value,token=++request;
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
 function changeCountry(){
  if(country.value===model.country)return;
  model.country=country.value;model.city=input.value='';load();
 }
 country?.addEventListener('input',changeCountry);country?.addEventListener('change',changeCountry);
 input.oninput=()=>{model.city='';suggest()};
 input.onfocus=()=>{if(model.city)input.select();suggest()};
 input.onclick=suggest;
 input.onblur=()=>{close();if(ready)note.textContent=input.value&&!model.city?'Select a city from the list.':''};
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
 load();
}
function renderSetup(){const scroll=root.querySelector('.setup')?window.scrollY:0;root.innerHTML=`${top(true)}<main class="setup single-setup"><div class="setup-header"><h1>${editing?'Edit profile':'Create your profile'}</h1><button data-action="${editing?'cancel-edit':'exit-setup'}" class="btn ghost">Cancel</button></div><form id="setup-form" novalidate>${signupOpen&&!user?`<section class="setup-section" aria-labelledby="setup-account"><h2 id="setup-account">Account</h2><div class="field"><label for="signup-email">Email address</label><input id="signup-email" data-credential="email" type="email" autocomplete="email" value="${E(credentials.email)}" placeholder="Email address" required></div><div class="field"><label for="signup-password">Password</label><div class="password-wrap"><input id="signup-password" data-credential="password" type="password" autocomplete="new-password" minlength="8" placeholder="At least 8 characters" required><button type="button" data-action="reveal" aria-controls="signup-password" aria-label="Show password" aria-pressed="false">Show</button></div></div></section>`:''}<section class="setup-section" aria-labelledby="setup-about"><h2 id="setup-about">About you</h2><div class="field-label">Profile photos · Add 1 to 3</div><div class="photos">${[0,1,2].map(i=>`<div class="photo-slot" ${draft.photos[i]?'':'data-action="photo"'} data-index="${i}" ${draft.photos[i]?'':'role="button" tabindex="0"'}>${draft.photos[i]?`<img src="${imgURL(draft.photos[i])}" alt="Profile photo ${i+1}">${i===0?'<span class="photo-primary">Main</span>':`<button type="button" class="photo-primary" data-action="make-main" data-index="${i}" aria-label="Use photo ${i+1} as main photo">Set main</button>`}<button type="button" class="remove" data-action="remove-photo" data-index="${i}" aria-label="Remove photo ${i+1}">×</button>`:'<span class="plus">+</span><span>Add photo</span>'}</div>`).join('')}</div><input id="photo-input" type="file" accept="image/*" hidden>${setupField('name','First name','text','maxlength="40" autocomplete="given-name"')}<div class="field"><label for="birthdate">Date of birth</label><input id="birthdate" type="date" autocomplete="bday" data-field="birthdate" min="${birthLimit(121,1)}" max="${birthLimit(18)}" value="${E(draft.birthdate||'')}" aria-describedby="age-hint" required><small class="muted" id="age-hint" aria-live="polite">${birthHint(draft.birthdate)}</small></div><div class="field-label">Gender</div>${choice('gender',Object.fromEntries(Object.entries(genderLabels).filter(([k])=>k!=='all')))}</section><section class="setup-section" aria-labelledby="setup-food"><h2 id="setup-food">Food &amp; drink</h2><div class="field"><label for="favorite-food">What is your favourite food?</label><textarea id="favorite-food" data-field="favoriteFood" class="food-textarea" maxlength="1000" placeholder="I love homemade pasta, sushi and a good coffee…" rows="4">${E((draft.likes||[]).join(', '))}</textarea></div><div class="field"><label for="disliked-food">What food do you not like at all?</label><textarea id="disliked-food" data-field="dislikedFood" class="food-textarea" maxlength="1000" placeholder="Seafood, mushrooms, olives…" rows="4">${E((draft.dislikes||[]).join(', '))}</textarea></div></section><section class="setup-section" aria-labelledby="setup-dating"><h2 id="setup-dating">Dating preferences</h2><div class="field"><label for="country">Country</label><select id="country" data-field="country" autocomplete="country-name" required><option value="" disabled ${!draft.country?'selected':''}>Select your country</option>${draft.country&&!countries.includes(draft.country)?`<option value="${E(draft.country)}" selected>${E(draft.country)}</option>`:''}${countries.map(c=>`<option value="${E(c)}" ${draft.country===c?'selected':''}>${E(c)}</option>`).join('')}</select></div>${cityField()}<div class="field-label">Who should pay for the date?</div>${choice('pay',payLabels)}<div class="field-label">Who would you like to date?</div>${choice('want',genderLabels)}</section>${signupOpen&&!user?`<div class="consent"><input id="signup-consent" type="checkbox" data-credential="consent" aria-labelledby="signup-consent-text" ${credentials.consent?'checked':''} required><span id="signup-consent-text"><label for="signup-consent">I am 18 or older and agree to the</label> <button type="button" class="safety-link" data-action="legal" data-value="terms">terms</button> <label for="signup-consent">and acknowledge the</label> <button type="button" class="safety-link" data-action="legal" data-value="privacy">privacy policy</button>.</span></div>`:''}<div id="notice" class="notice" role="alert"></div><button type="submit" class="btn full setup-submit">${editing?'Save profile':signupOpen&&!user?'Create account':'Start discovering'}</button>${user&&!profile?'<button type="button" class="btn ghost full" data-action="delete-account">Delete account</button>':''}</form></main>`;bindCity();const pass=root.querySelector('#signup-password');if(pass)pass.value=credentials.password;if(scroll)window.scrollTo(0,scroll)}
function validateSetup(){if(signupOpen&&!user){const email=document.getElementById('signup-email');if(!credentials.email.trim()||!email?.validity.valid)return ['Enter a valid email address.','#signup-email'];if(credentials.password.length<8)return ['Choose a password with at least 8 characters.','#signup-password'];}if(draft.name.trim().length>40)return ['Use up to 40 characters for your name.','#name'];if(!draft.name.trim())return ['Enter your first name.','#name'];if(!validBirthdate(draft.birthdate))return ['Enter a valid birthdate. You must be 18 to 120 years old.','#birthdate'];if(!draft.gender)return ['Choose your gender.','[data-field="gender"]'];if(!draft.photos.length)return ['Add at least one profile photo.','.photo-slot'];if(!(draft.likes||[]).some(x=>x.trim()))return ['Tell us what you like to eat or drink.','#favorite-food'];if(!draft.country.trim())return ['Select your country.','#country'];if(draft.city.trim().length>80)return ['Use up to 80 characters for your city.','#city'];if(!draft.city.trim())return ['Select a city from the dropdown.','#city'];if(draft.likes.join(', ').trim()===draft.dislikes.join(', ').trim())return ['Choose different foods for likes and dislikes.','#favorite-food'];if(!draft.pay)return ['Choose your payment preference.','[data-field="pay"]'];if(!draft.want)return ['Choose who you would like to date.','[data-field="want"]'];if(signupOpen&&!user&&!credentials.consent)return ['Confirm your age and acknowledge the terms and privacy policy.','#signup-consent'];return null}
function setupError(msg,selector){error(msg);toast(msg);const field=document.querySelector(selector);if(field){field.scrollIntoView({block:'center'});field.focus({preventScroll:true})}}
function personCard(p,self=false,actions=''){const photos=(p.photos||[]).map(imgURL).filter(Boolean),idx=Math.max(0,Math.min(photoIndex,Math.max(0,photos.length-1)));return `<article class="profile-card" id="swipe-card"><div class="profile-visual" data-gallery data-count="${photos.length}" data-index="${idx}" role="region" aria-label="${E(p.name)}’s photos" ${photos.length>1?'tabindex="0"':''}><div class="profile-photo"><div class="photo-track" style="transform:translateX(-${idx*100}%)">${(photos.length?photos:['']).map((src,i)=>`<div class="photo-slide" aria-hidden="${i!==idx}"><span class="avatar-fallback">${icon('profile')}<span>${src?'Photo unavailable':'No photo yet'}</span></span>${src?`<img src="${src}" alt="${E(p.name)} — photo ${i+1}" draggable="false" ${i===idx?'fetchpriority="high"':''} onerror="this.remove()">`:''}</div>`).join('')}</div><div class="swipe-stamp yes">DATE</div><div class="swipe-stamp no">PASS</div></div>${photos.length>1?`<div class="gallery-nav"><button class="photo-arrow prev" data-action="photo-prev" aria-label="Previous photo" ${idx===0?'disabled':''}><svg viewBox="0 0 24 24"><path d="m15 5-7 7 7 7"/></svg></button><div class="photo-dots">${photos.map((_,i)=>`<button data-action="photo-index" data-index="${i}" class="${i===idx?'on':''}" aria-label="Photo ${i+1}" aria-current="${i===idx?'true':'false'}"></button>`).join('')}</div><button class="photo-arrow next" data-action="photo-next" aria-label="Next photo" ${idx===photos.length-1?'disabled':''}><svg viewBox="0 0 24 24"><path d="m9 5 7 7-7 7"/></svg></button><span class="photo-count sr-only" aria-live="polite">${idx+1} / ${photos.length}</span></div>`:''}</div><div class="profile-body"><div class="person-title"><div><h2>${E(p.name)}, ${E(p.birthdate?yearsOld(p.birthdate):p.age)}</h2><div class="location">${icon('pin')}<span>${E(p.city)}, ${E(p.country)} · ${E(genderLabels[p.gender]||p.gender)}</span></div>${presence(p)}</div>${!self?'<button class="profile-options" data-action="safety" aria-label="Report or block profile"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="5" cy="12" r="1.7"/><circle cx="12" cy="12" r="1.7"/><circle cx="19" cy="12" r="1.7"/></svg></button>':''}</div><div class="food-profile"><h3>Favourite food &amp; drink</h3><p class="food-description">${E((p.likes||[]).join(', '))||'Not specified'}</p></div><div class="food-profile"><h3>Food &amp; drink I don’t like</h3><p class="food-description">${E((p.dislikes||[]).join(', '))||'Not specified'}</p></div><div class="pay"><span class="muted">Payment preference</span><strong>${E(payLabels[p.pay]||'Not specified')}</strong></div>${self?`<div class="pay"><span class="muted">Interested in</span><strong>${E(genderLabels[p.want])}</strong></div>`:''}${actions}</div></article>`}
function showPhoto(index){const gallery=document.querySelector('[data-gallery]');if(!gallery)return;const n=+gallery.dataset.count;if(!n)return;const i=Math.max(0,Math.min(index,n-1));photoIndex=i;gallery.dataset.index=i;const track=gallery.querySelector('.photo-track');track.classList.remove('dragging');track.style.transform=`translateX(-${i*100}%)`;gallery.querySelectorAll('.photo-dots button').forEach((b,j)=>{b.classList.toggle('on',j===i);b.setAttribute('aria-current',j===i?'true':'false')});gallery.querySelectorAll('.photo-slide').forEach((el,j)=>el.setAttribute('aria-hidden',String(j!==i)));const prev=gallery.querySelector('.photo-arrow.prev'),next=gallery.querySelector('.photo-arrow.next'),counter=gallery.querySelector('.photo-count');if(prev)prev.disabled=i===0;if(next)next.disabled=i===n-1;if(counter)counter.textContent=`${i+1} / ${n}`}
function bindGallery(){const gallery=document.querySelector('[data-gallery]');if(!gallery||+gallery.dataset.count<2)return;const track=gallery.querySelector('.photo-track');let gesture=null;gallery.addEventListener('pointerdown',e=>{if(e.target.closest('button')||loading||!e.isPrimary||(e.pointerType==='mouse'&&e.button!==0))return;gesture={id:e.pointerId,x:e.clientX,y:e.clientY,dx:0,horizontal:false};gallery.setPointerCapture(e.pointerId)});gallery.addEventListener('pointermove',e=>{if(!gesture||gesture.id!==e.pointerId)return;const dx=e.clientX-gesture.x,dy=e.clientY-gesture.y;if(!gesture.horizontal){if(Math.abs(dy)>12&&Math.abs(dy)>Math.abs(dx)){gesture=null;return}if(Math.abs(dx)<8||Math.abs(dx)<Math.abs(dy))return;gesture.horizontal=true;track.classList.add('dragging')}gesture.dx=dx;const n=+gallery.dataset.count,i=+gallery.dataset.index;const offset=(i===0&&dx>0)||(i===n-1&&dx<0)?dx*.17:dx;track.style.transform=`translateX(calc(-${i*100}% + ${offset}px))`});function finish(e,cancel=false){if(!gesture||gesture.id!==e.pointerId)return;const g=gesture;gesture=null;const i=+gallery.dataset.index;const threshold=Math.min(65,gallery.clientWidth*.18);if(!cancel&&g.horizontal&&Math.abs(g.dx)>threshold)showPhoto(i+(g.dx<0?1:-1));else showPhoto(i)}gallery.addEventListener('pointerup',e=>finish(e));gallery.addEventListener('pointercancel',e=>finish(e,true));gallery.addEventListener('lostpointercapture',e=>finish(e,true));gallery.addEventListener('keydown',e=>{if(e.key==='ArrowLeft'||e.key==='ArrowRight'){e.preventDefault();showPhoto(+gallery.dataset.index+(e.key==='ArrowRight'?1:-1))}})}
const nativeApp=document.documentElement.classList.contains('native-app');
let quota=null,checkoutReady=false,checkingOut=false;
async function fetchQuota(){
 const member=user?.id;
 if(!member)return;
 const result=await rpc('like_status',{web_app:!nativeApp}).catch(()=>null);
 if(user?.id===member)quota=result;
}
const leftToday=()=>quota?Math.max(0,quota.daily-quota.used):0;
function likeSummary(){
 if(!quota||profile?.moderation_status!=='approved')return '';
 const label=leftToday()+'/'+quota.daily+' likes left';
 return '<button class="quota-link" data-action="premium" title="FoodDate+">'+label+'</button>';
}
function planCard(){
 if(!user||!profile||!quota)return '';
 const q=quota;
 const active=!nativeApp&&!!q.expires,price='CHF '+(q.cents/100).toFixed(2);
 const heading=nativeApp&&!active&&!leftToday()?'Daily like limit reached':active?'Your FoodDate+ pass':q.premium+' likes a day';
 const status=active?'Active until '+new Date(q.expires).toLocaleString():'One payment · No automatic renewal';
 let action='';
 if(!active){
  if(profile?.moderation_status!=='approved')action='<p class="plus-state">Account suspended.</p>';
  else if(nativeApp)action='<button type="button" class="btn full" disabled>Buy FoodDate+ · '+price+'</button><p class="plus-state">Coming soon to '+(androidClient?'Google Play':'the App Store')+'. Purchases are disabled in this preview.</p>';
  else if(checkoutReady)action='<button type="button" class="btn full" data-action="buy-premium">Buy FoodDate+ · '+price+'</button><p class="plus-state">Secure checkout with Stripe</p>';
  else action='<p class="plus-state">Purchases are not available yet.</p>';
 }
 return '<section class="pass-card" aria-label="FoodDate+"><div class="pass-label">FoodDate+</div><h2>'+heading+'</h2><p>'+ (active?leftToday()+' of '+q.daily+' web likes left today.':(q.premium-q.free)+' more daily likes than the free plan.')+'</p><div class="plus-meter"><span style="width:'+Math.round(100*(active?leftToday():q.free)/q.premium)+'%"></span></div><div class="plus-scale"><span>'+q.free+' free</span><strong>'+q.premium+' with FoodDate+</strong></div><p>Likes reset at midnight UTC. Passes are unlimited. FoodDate+ also shows who liked you'+(nativeApp?'':' on the web')+'.</p>'+(active?'':'<div class="plus-price"><strong>'+price+'</strong> for '+q.days+' days</div>')+'<p>'+status+'</p>'+action+'</section>';
}
async function checkCheckout(){
 checkoutReady=false;
 if(nativeApp||!user||quota?.expires||profile?.moderation_status!=='approved')return;
 const member=user.id;
 const {data,error}=await db.functions.invoke('premium',{body:{action:'availability'}});
 if(member===user?.id)checkoutReady=!error&&data?.available===true;
}
async function openPremium(){
 if(!user||!profile)return;
 await fetchQuota();
 await checkCheckout();
 if(!quota)return toast('Plan information unavailable.');
 dialog(planCard()+'<button class="btn secondary full" data-action="close-dialog">Close</button>');
}
async function buyPremium(button){
 if(nativeApp||checkingOut||!checkoutReady||!quota||quota.expires)return;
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
 toast(!error&&data?.paid&&quota?.expires?'FoodDate+ activated.':'Payment not verified yet. Check Settings before retrying.');
}
let incomingTotal=0,likesExpiry=0,viewRequest=0;
function presence(p){
 if(!p?.seen_minute)return '';
 return '<span class="presence" data-seen="'+Number(p.seen_minute)+'">'+seenLabel(p.seen_minute)+'</span>';
}
function seenLabel(t){
 const minutes=Math.max(0,Math.floor(Date.now()/60000)-t);
 return minutes<3?'Online now':minutes<60?'Last seen '+minutes+' min ago':minutes<1440?'Last seen '+Math.floor(minutes/60)+' h ago':minutes<10080?'Last seen '+Math.floor(minutes/1440)+' d ago':'Last seen over a week ago';
}
function heartbeat(){
 if(!user||!profile||document.hidden)return;
 rpc('touch_presence').catch(()=>{});
 document.querySelectorAll('[data-seen]').forEach(el=>{el.textContent=seenLabel(+el.dataset.seen)});
 if(page==='likes'&&!editing&&likesExpiry&&likesExpiry<=Date.now()){candidates=[];likesExpiry=0;renderDiscover()}
}
setInterval(heartbeat,60000);
document.addEventListener('visibilitychange',heartbeat);
function locationKey(){return 'fooddate-location-'+user.id}
const filterDefaults={town:'',min_age:null,max_age:null,payment:'any',recent:'any'};
const payments={any:'Doesn’t matter',pay:'I pay',notpay:'They pay'};
const activity={any:'Anyone',online:'Online now',day:'Last 24 hours',week:'Last 7 days'};
const localFilters=new Map();
function discoverFilters(){
 const f={...filterDefaults},key=locationKey();
 let saved=localFilters.get(key);
 if(!saved)try{saved=JSON.parse(localStorage.getItem(key))}catch{}
 if(!saved)return f;
 if(saved.home===profile?.country&&saved.origin===profile?.city&&typeof saved.town==='string')f.town=saved.town;
 for(const k of ['min_age','max_age'])if(Number.isInteger(saved[k])&&saved[k]>=18&&saved[k]<=99)f[k]=saved[k];
 if(Object.hasOwn(payments,saved.payment))f.payment=saved.payment;
 if(Object.hasOwn(activity,saved.recent))f.recent=saved.recent;
 return f;
}
function activeFilters(f){
 return [f.town,f.min_age,f.max_age,f.payment!=='any',f.recent!=='any'].filter(Boolean).length;
}
function filterDialog(){
 const f=discoverFilters();
 const group=(key,label,values)=>`<fieldset class="filter-group"><legend>${label}</legend><div>${Object.entries(values).map(([v,text])=>`<label><input type="radio" name="${key}" value="${v}" ${v===f[key]?'checked':''}><span>${E(text)}</span></label>`).join('')}</div></fieldset>`;
 const age=(key,label,hint)=>`<label>${label}<input type="number" inputmode="numeric" min="18" max="99" id="${key}" name="${key}" placeholder="${hint}" value="${f[key]??''}"></label>`;
 dialog(`<div class="filters-title"><h2>Discover filters</h2><button type="button" aria-label="Close filters" class="btn ghost" data-action="close-dialog">✕</button></div>
 <form id="location-form">
 ${cityField({city:f.town},true)}
 <p class="filter-tip">Closest cities first, then the rest of ${E(profile.country)}.</p>
 <div class="filter-ages">${age('min_age','Minimum age','18')}${age('max_age','Maximum age','Any')}</div>
 ${group('payment','Payment preference',payments)}
 ${group('recent','Recently active',activity)}
 <div class="filters-footer"><button type="button" class="btn ghost" data-action="clear-location">Reset filters</button><button type="submit" class="btn">Apply filters</button></div></form>`);
 const form=overlay.querySelector('form');
 form.cityModel={country:profile.country,city:f.town};
 bindCity(form.cityModel,form,true);
}
async function applyFilters(form){
 const next={...filterDefaults};
 if(form){
  for(const k of ['payment','recent'])next[k]=form.elements[k].value;
  for(const k of ['min_age','max_age'])next[k]=form.elements[k].valueAsNumber||null;
  if(next.min_age&&next.max_age&&next.min_age>next.max_age){
   form.elements.max_age.focus();toast('Maximum age must be at least the minimum age.');return;
  }
  if(form.querySelector('#town').value.trim()&&!form.cityModel.city){
   form.querySelector('#town').focus();toast('Choose a city from the list or leave it blank.');return;
  }
  next.town=form.cityModel.city;
 }
 const key=locationKey();next.home=profile.country;next.origin=profile.city;localFilters.set(key,next);
 try{if(form)localStorage.setItem(key,JSON.stringify(next));else localStorage.removeItem(key)}catch{}
 closeDialog();await navigate('discover');
}
async function loadLikes(){
 const owner=user.id,request=++viewRequest;
 await fetchQuota();
 const data=await rpc('incoming_likes',{web_app:!nativeApp});
 if(request!==viewRequest||owner!==user?.id||page!=='likes')return;
 likesExpiry=nativeApp?0:Date.parse(quota?.expires)||0;
 const people=likesExpiry>Date.now()?data.people:[];
 await preparePhotos(people);
 if(request!==viewRequest||owner!==user?.id||page!=='likes')return;
 incomingTotal=data.total;candidates=people;candidateIndex=0;photoIndex=0;
}
function likesPanel(){
 const n=incomingTotal;
 return `<section class="status-panel"><h2>${n?n+(n===1?' person likes you':' people like you'):'No new likes yet'}</h2>
 ${n?`<div class="secret-likes" aria-hidden="true">${'<span></span>'.repeat(Math.min(n,3))}</div>${nativeApp?'<button class="btn" data-action="premium">Preview FoodDate+</button>':'<button class="btn" data-action="premium">See who liked you with FoodDate+</button>'}`:'<p>When someone likes you, they’ll appear here.</p><button class="btn" data-action="nav" data-value="discover">Discover people</button>'}</section>`;
}
function renderDiscover(){const likes=page==='likes',count=activeFilters(discoverFilters()),ready=profile?.moderation_status==='approved',p=ready?candidates[candidateIndex]:null;root.innerHTML=`${top()}<main class="app discover-page ${p?'has-candidate':''}"><div class="app-heading"><h1>${likes?'Likes you'+(incomingTotal?' ('+incomingTotal+')':''):'Discover'}</h1>${likes?'':`<button class="location-filter" data-action="location">${icon('filters')}Filters${count?' ('+count+')':''}</button>`}</div><div class="discover-layout"><section>${!ready?'<section class="status-panel"><h2>Account suspended</h2></section>':likes&&!p?likesPanel():p?personCard(p,false,`<div class="swipe-actions"><button class="btn secondary" data-action="swipe" data-value="no">${icon('x')} Pass</button><button class="btn" data-action="swipe" data-value="yes">${icon('heart')} Date</button></div>`):`<div class="empty"><h2>You’re all caught up.</h2><p>${count?'No more profiles match your filters.':'There are no more profiles to show with your current preferences.'}</p>${count?'<button class="btn secondary full" data-action="clear-location">Reset filters</button>':''}<button class="btn full" data-action="refresh">Refresh profiles</button></div>`}</section></div></main>`;if(p){bindGallery();bindSwipe()}}
function renderMatches(){const m=matches.find(x=>x.id===currentMatch);if(currentMatch&&!m)currentMatch=null;root.innerHTML=`${top()}<main class="app"><div class="app-heading"><div><h1>Matches</h1></div><span class="small muted">${matches.length} ${matches.length===1?'match':'matches'}</span></div>${matches.length?`<section class="match-layout ${m?'open':''}"><div class="match-list"><div class="match-list-title">Your conversations</div>${matches.map(x=>`<button data-action="open-match" data-value="${E(x.id)}" class="match-row ${x.id===currentMatch?'active':''}">${avatar(x.person)}<div class="meta"><strong>${E(x.person.name)}</strong><p>${E(x.last||'You matched! Say hello.')}</p></div><span class="muted">›</span></button>`).join('')}</div><div class="chat">${m?`<div class="chat-head"><button class="back-chat" data-action="close-chat" aria-label="Back to matches">‹</button>${avatar(m.person)}<div class="chat-name"><strong>${E(m.person.name)}, ${E(m.person.age)}</strong><div class="small muted">${E(m.person.city)}</div>${presence(m.person)}</div><button class="safety-link" data-action="safety" aria-label="Conversation options">Options ···</button></div><div class="chat-body" id="chat-body"></div><div class="meetup-toolbar"><button data-action="propose-meetup">${icon('pin')} Propose a meetup</button><span class="small muted">Meet before the meal</span></div><form class="chat-form" id="chat-form"><input class="input" name="message" placeholder="Write a message…" maxlength="2000" required autocomplete="off" aria-label="Message"><button class="btn" type="submit" aria-label="Send message">${icon('send')}</button></form>`:'<div class="chat-placeholder">Select a match to start chatting.</div>'}</div></section>`:`<div class="empty"><h2>No matches yet.</h2><p>When someone you want to date likes you back, you’ll find them here.</p><button class="btn" data-action="nav" data-value="discover">Discover profiles</button></div>`}</main>`;if(m)renderMessages(true)}
function meetupStatus(m){return m.status==='pending'&&new Date(m.meeting_at).getTime()<=Date.now()?'expired':m.status}
function meetupCard(m){const mine=m.proposer===user.id, status=meetupStatus(m), labels={pending:'Awaiting acceptance',accepted:'Accepted',declined:'Declined',cancelled:'Cancelled',expired:'Expired'}, date=new Date(m.meeting_at).toLocaleString([], {weekday:'short',day:'numeric',month:'short',year:'numeric',hour:'2-digit',minute:'2-digit',timeZoneName:'short'});let actions='';const action=(label,v,primary=false)=>`<button class="btn ${primary?'':'secondary'}" data-action="meetup-response" data-value="${E(v)}" data-id="${E(m.id)}">${label}</button>`;if(status==='pending'){actions=mine?action('Withdraw proposal','cancelled'):action('Decline','declined')+action('Accept meetup','accepted',true);}else if(status==='accepted'&&new Date(m.meeting_at).getTime()>Date.now())actions=action('Cancel meetup','cancelled');return `<article class="meetup-card ${mine?'mine':''}"><div class="meetup-card-head"><span>${icon('pin')} Meetup proposal</span><span class="meetup-state ${E(status)}">${labels[status]||'Unknown'}</span></div><div class="meetup-details"><div><small>Meetup place</small><strong>${E(m.meeting_place)}</strong></div><div><small>Date & time · your local time</small><strong>${E(date)}</strong></div>${m.restaurant?`<div><small>Restaurant afterwards</small><strong>${E(m.restaurant)}</strong></div>`:''}<p>${status==='pending'?(mine?'Waiting for your date to accept.':'Accept to confirm your meetup together.'):status==='accepted'?'You both agreed to meet.':status==='expired'?'The proposed time has passed.':'This meetup is no longer planned.'}</p></div>${''}${actions?`<div class="meetup-actions">${actions}</div>`:''}<time>${E(new Date(m.created_at).toLocaleTimeString([],{hour:'2-digit',minute:'2-digit'}))}</time></article>`}
function renderMessages(force=false){const el=document.getElementById('chat-body');if(!el)return;const bottom=el.scrollHeight-el.scrollTop-el.clientHeight<80;const items=[...messages.map(x=>({...x,kind:'message'})),...meetups.filter(m=>m.match_id===currentMatch).map(x=>({...x,kind:'meetup'}))].sort((a,b)=>new Date(a.created_at)-new Date(b.created_at));const html=items.length?items.map(x=>x.kind==='meetup'?meetupCard(x):`<div class="bubble ${x.sender===user.id?'mine':''}">${E(x.body)}<time>${E(new Date(x.created_at).toLocaleTimeString([],{hour:'2-digit',minute:'2-digit'}))}</time></div>`).join(''):`<div class="starter"><strong>You matched!</strong>Pick a question to edit before sending.<button type="button" data-action="starter">What’s one dish you’d travel for?</button><button type="button" data-action="starter">Where’s your favourite spot for a first date?</button><button type="button" data-action="starter">Would you rather meet for brunch or dinner?</button></div>`;if(el.innerHTML!==html)el.innerHTML=html;if(force||bottom)el.scrollTop=el.scrollHeight}
function proposeMeetup(){if(!currentMatch)return;const now=new Date();now.setMinutes(now.getMinutes()-now.getTimezoneOffset());const day=now.toISOString().slice(0,10);dialog(`<h2>Propose a meetup</h2><p>Choose somewhere public to meet before going to the restaurant together.</p><form id="meetup-form" class="meetup-form" data-match="${E(currentMatch)}"><div class="field"><label for="meeting-place">Meetup place</label><input id="meeting-place" name="place" placeholder="Main station, outside the entrance" required maxlength="250"></div><div class="grid2"><div class="field"><label for="meeting-date">Date</label><input id="meeting-date" name="date" type="date" min="${day}" required></div><div class="field"><label for="meeting-time">Time</label><input id="meeting-time" name="time" type="time" required></div></div><div class="field"><label for="restaurant">Restaurant afterwards (optional)</label><input id="restaurant" name="restaurant" maxlength="250" placeholder="Restaurant name or address"></div><div class="meetup-form-note">Time is entered in your device’s local time zone. No live location is shared. Your date must accept the proposal.</div><button type="submit" class="btn full">Send meetup proposal</button><button type="button" class="btn secondary full" data-action="close-dialog">Cancel</button></form>`)}
async function submitMeetup(form){const f=new FormData(form),id=form.dataset.match;if(!id||id!==currentMatch)throw Error('Open the conversation again.');const place=String(f.get('place')).trim(),restaurant=String(f.get('restaurant')).trim(),date=new Date(`${f.get('date')}T${f.get('time')}`);if(!place||!Number.isFinite(date.getTime())||date.getTime()<=Date.now())throw Error('Choose a meeting place and a future date and time.');if(restaurant&&restaurant.toLowerCase()===place.toLowerCase())throw Error('Choose a meeting point separate from the restaurant.');await rpc('propose_meetup',{match_key:id,place,meeting_time:date.toISOString(),restaurant_name:restaurant||null});closeDialog();await loadMessages(id);renderMessages(true);toast('Meetup proposal sent.')}
async function respondMeetup(id,status){const matchId=currentMatch,m=meetups.find(x=>x.id===id&&x.match_id===matchId);if(!m)return;await rpc('respond_meetup',{meetup_key:id,new_status:status});refreshAlerts();await loadMessages(matchId);toast(status==='accepted'?'Meetup accepted.':status==='declined'?'Meetup declined.':'Meetup cancelled.')}

function render(){if(!user&&signupOpen)renderSetup();else if(!user)renderAuth();else if(!profile||editing)renderSetup();else if(page==='settings')renderSettings();else if(page==='discover')renderDiscover();else if(page==='matches')renderMatches();else renderDiscover()}
function rememberPending(email){try{sessionStorage.setItem('fooddate.pending-signup',JSON.stringify({email,draft,createdAt:Date.now()}));return true}catch{return false}}
function pendingFor(email){try{const p=JSON.parse(sessionStorage.getItem('fooddate.pending-signup')||'null');if(p&&Date.now()-p.createdAt>86400000){clearPending();return null}return p&&p.email===String(email||'').toLowerCase()?p.draft:null}catch{return null}}
function clearPending(){try{sessionStorage.removeItem('fooddate.pending-signup')}catch{}}
function startSignup(){signupOpen=true;credentials={email:'',password:'',consent:false};draft=blank();editing=false;renderSetup();window.scrollTo(0,0)}
async function loadProfile(){{const {data,error:e}=await db.from('profiles').select('*').eq('id',user.id).maybeSingle();if(e)throw e;profile=data||null}draft=profile?structuredClone(profile):pendingFor(user.email)||blank();step=0;editing=false;signupOpen=false;page='discover';if(profile){syncDevice("refresh").catch(()=>{});if(pendingFor(user.email))clearPending();await loadCandidates()}else if(pendingFor(user.email)){try{await saveProfile();return}catch(e){renderSetup();error('Account verified. Finish saving your profile: '+e.message);return}}render()}
async function loadCandidates(){const request=++viewRequest;await fetchQuota();{const member=user.id;
 const {data:status,error:statusError}=await db.from('profiles').select('moderation_status').eq('id',member).maybeSingle();
 if(statusError)throw statusError;
 if(request!==viewRequest||member!==user?.id||!profile)return;
 profile.moderation_status=status?.moderation_status||'rejected';
 candidates=[];
 if(profile.moderation_status==='approved'){
  heartbeat();refreshAlerts();
  const {data,error:e}=await db.rpc('discover_local',discoverFilters());if(e)throw e;
  if(request!==viewRequest||member!==user?.id)return;candidates=data||[];
 }await preparePhotos([profile,...candidates])}candidateIndex=0;photoIndex=0}
async function saveProfile(){{for(let i=0;i<draft.photos.length;i++){if(draft.photos[i].startsWith('data:image/')){const blob=await (await fetch(draft.photos[i])).blob();draft.photos[i]=await storePhoto(blob)}}}const row={id:user.id,name:draft.name.trim(),birthdate:draft.birthdate,gender:draft.gender,want:draft.want,country:draft.country.trim(),city:draft.city.trim(),likes:[draft.likes.join(', ').trim()],dislikes:(draft.dislikes||[]).join(', ').trim()?[(draft.dislikes||[]).join(', ').trim()]:[],pay:draft.pay,photos:draft.photos};{const {error:e}=await db.from('profiles').upsert(row);if(e)throw e}profile={...row,moderation_status:'approved'};const wasEditing=editing;editing=false;signupOpen=false;credentials={email:'',password:'',consent:false};if(pendingFor(user.email))clearPending();page=wasEditing?'settings':'discover';await loadCandidates();render()}
async function loadMatches(){{const {data,error:e}=await db.rpc('my_matches');if(e)throw e;matches=(data||[]).map(m=>({id:m.id,person:m.person,last:m.last_message}));await preparePhotos(matches.map(m=>m.person))}}
async function loadMessages(id){const g=++generation;let result,plans;{const [chat,meet]=await Promise.all([db.from('messages').select('id,sender,body,created_at').eq('match_id',id).order('created_at',{ascending:false}).order('id',{ascending:false}).limit(300),db.from('meetups').select('*').eq('match_id',id).order('created_at',{ascending:false}).limit(100)]);if(chat.error)throw chat.error;if(meet.error)throw meet.error;result=(chat.data||[]).reverse();plans=meet.data||[]}if(g===generation&&currentMatch===id){messages=result;meetups=plans;renderMessages()}}
function stopPoll(){clearInterval(poll);poll=null;generation++}
function startPoll(){stopPoll();poll=setInterval(async()=>{if(page!=='matches'||!user)return;try{const before=JSON.stringify(matches);await loadMatches();if(page!=='matches'||!user)return;if(currentMatch&&!matches.some(m=>m.id===currentMatch)){currentMatch=null;messages=[];renderMatches();toast('This match is no longer available.');return}if(before!==JSON.stringify(matches)){const input=document.querySelector('#chat-form input');const text=input?.value||'', focused=document.activeElement===input;renderMatches();const next=document.querySelector('#chat-form input');if(next){next.value=text;if(focused)next.focus()}}if(currentMatch)await loadMessages(currentMatch)}catch(e){console.warn(e.message)}},3500)}
async function navigate(p){viewRequest++;stopPoll();page=p;candidates=[];likesExpiry=0;incomingTotal=0;root.innerHTML=top()+'<main class="app" aria-busy="true"></main>';photoIndex=0;currentMatch=null;messages=[];try{if(p==='matches'){await loadMatches();if(page===p)startPoll()}else if(p==='discover')await loadCandidates();else if(p==='likes')await loadLikes()}catch(e){if(page===p)root.innerHTML=top()+'<main class="app status-panel"><h2>Couldn’t load this page</h2><button class="btn" data-action="nav" data-value="'+E(p)+'">Try again</button></main>';return}if(page!==p)return;render();window.scrollTo(0,0)}
async function swipe(v){if(loading)return;const p=candidates[candidateIndex];if(!p)return;loading=true;const card=document.getElementById('swipe-card');try{let matchId=null;{const {data,error:e}=await db.rpc(nativeApp?'record_swipe':'web_swipe',{target:p.id,decision:v==='yes'});if(e)throw e;matchId=data;if(v==='yes'&&quota){quota.used++;await fetchQuota().catch(()=>{})}}if(card){card.style.transform=`translateX(${v==='yes'?120:-120}px) rotate(${v==='yes'?9:-9}deg)`;card.style.opacity='0';await new Promise(r=>setTimeout(r,160))}if(card&&!card.isConnected)return;candidateIndex++;photoIndex=0;if(page==='likes'){incomingTotal=Math.max(0,incomingTotal-1);if(incomingTotal&&!candidates[candidateIndex])await loadLikes()}else if(candidateIndex>=100&&!candidates[candidateIndex]){await loadCandidates()}renderDiscover();if(matchId)matchDialog(p,matchId)}catch(e){if(e.message==='Daily like limit reached'){await fetchQuota().catch(()=>{});await openPremium().catch(()=>toast('Daily like limit reached.'))}else toast(e.message||'Could not save swipe.');if(card){card.style.transform='';card.style.opacity=''}}finally{loading=false}}
function bindSwipe(){const el=document.getElementById('swipe-card');let x=0,y=0,dx=0,drag=false;el.addEventListener('pointerdown',e=>{if(e.target.closest('button,.profile-visual')||loading||(e.pointerType==='mouse'&&e.button!==0))return;x=e.clientX;y=e.clientY;dx=0;drag=true;el.setPointerCapture(e.pointerId);el.style.transition='none'});el.addEventListener('pointermove',e=>{if(!drag)return;dx=e.clientX-x;const dy=e.clientY-y;if(Math.abs(dy)>Math.abs(dx)&&Math.abs(dy)>16){reset();return}if(Math.abs(dx)<10)return;el.style.transform=`translateX(${dx}px) rotate(${dx/22}deg)`;el.querySelector('.yes').style.display=dx>30?'block':'none';el.querySelector('.no').style.display=dx< -30?'block':'none'});function reset(){drag=false;el.style.transition='';el.style.transform='';el.querySelectorAll('.swipe-stamp').forEach(s=>s.style.display='none')}el.addEventListener('pointerup',()=>{if(!drag)return;const delta=dx;reset();if(Math.abs(delta)>85)swipe(delta>0?'yes':'no')});el.addEventListener('pointercancel',reset)}
let overlayScroll=0;
function dialog(html){
 if(!overlay.firstElementChild){overlayScroll=window.scrollY;document.body.style.top=-overlayScroll+'px';document.documentElement.classList.add('modal-open');root.inert=true}
 overlay.innerHTML=`<div class="dialog-bg"><section class="dialog" role="dialog" aria-modal="true">${html}</section></div>`;overlay.querySelector('button')?.focus()}
function closeDialog(){
 if(!overlay.firstElementChild)return;
 overlay.innerHTML='';root.inert=false;document.documentElement.classList.remove('modal-open');document.body.style.top='';window.scrollTo(0,overlayScroll)
}
function matchDialog(p,id){dialog(`${avatar(p)}<div class="eyebrow">It’s mutual</div><h2>It’s a FoodDate!</h2><p>You and ${E(p.name)} both want to go on a date. Time to decide what’s on the menu.</p><button class="btn full" data-action="match-chat" data-value="${E(id)}">Start chatting</button><button class="btn secondary full" data-action="close-dialog">Keep discovering</button>`)}
async function openMatch(id){currentMatch=id;messages=[];meetups=[];renderMatches();await loadMessages(id);renderMessages(true)}
async function removeMatch(){const id=currentMatch;if(!id)return;{const {error:e}=await db.rpc('remove_match',{match_to_remove:id});if(e)throw e}currentMatch=null;messages=[];await loadMatches();closeDialog();renderMatches();refreshAlerts();toast('Match removed.')}
async function uploadPhoto(file){if(!file||setupBusy||photoBusy)return;const target=draft;photoBusy=true;try{if(!file.type.startsWith('image/'))throw Error('Choose an image file.');if(file.size>20*1024*1024)throw Error('Choose an image smaller than 20 MB.');const bitmap=await createImageBitmap(file);const scale=Math.min(1,1000/Math.max(bitmap.width,bitmap.height));const canvas=document.createElement('canvas');canvas.width=Math.max(1,Math.round(bitmap.width*scale));canvas.height=Math.max(1,Math.round(bitmap.height*scale));const ctx=canvas.getContext('2d');ctx.fillStyle='#fff';ctx.fillRect(0,0,canvas.width,canvas.height);ctx.drawImage(bitmap,0,0,canvas.width,canvas.height);bitmap.close();if(draft!==target)return;const url=canvas.toDataURL('image/jpeg',.72);if(draft.photos.length<3)draft.photos.push(url);renderSetup()}finally{photoBusy=false}}
async function storePhoto(blob){const path=`${user.id}/${crypto.randomUUID()}.jpg`;const {error:e}=await db.storage.from('profile-photos').upload(path,blob,{contentType:'image/jpeg'});if(e)throw e;return path}

async function authSubmit(form){const fd=new FormData(form),email=String(fd.get('email')).trim().toLowerCase(),pass=String(fd.get('password'));{const result=await db.auth.signInWithPassword({email,password:pass});if(result.error)throw result.error;user=result.data.user}await loadProfile()}
async function createAccount(){const email=credentials.email.trim().toLowerCase(),pass=credentials.password;{const result=await db.auth.signUp({email,password:pass,options:{data:{terms_version:'2026-12-16',adult_confirmed:true}}});if(result.error)throw result.error;if(!result.data.session){const saved=rememberPending(email);signupOpen=false;credentials={email:'',password:'',consent:false};draft=null;renderAuth();document.getElementById('email').value=email;error(saved?'Check your email to confirm your account, then log in here to finish creating your profile.':'Check your email to confirm your account, then log in. You may need to enter your profile details again.');window.scrollTo(0,0);return}user=result.data.user}signupOpen=false;credentials={email:'',password:'',consent:false};try{await saveProfile()}catch(e){renderSetup();throw e}}
async function logout(){if(pushDevice())await syncDevice('disable').catch(()=>pushCommand('disable').catch(()=>{}));clearAlerts();candidates=[];likesExpiry=0;incomingTotal=0;quota=null;checkoutReady=false;stopPoll();photoLinks.clear();{const {error:e}=await db.auth.signOut();if(e)throw e}user=null;profile=null;draft=null;editing=false;signupOpen=false;credentials={email:'',password:'',consent:false};clearPending();currentMatch=null;messages=[];closeDialog();renderAuth()}
let photoSlot=0;
let safetyTarget=null;
const reasonOptions=['Harassment or abuse','Inappropriate photo or text','Underage user','Fake profile or scam','Copyright or intellectual property','Other'];
const legalLinks=()=>`<div class="legal-links"><button class="safety-link" data-action="legal" data-value="privacy">Privacy policy</button><button class="safety-link" data-action="legal" data-value="terms">Terms & guidelines</button><button class="safety-link" data-action="legal" data-value="support">Support</button></div>`;
function legal(kind){let title='',body='';const contact=`<a href="mailto:${E(SUPPORT_EMAIL)}">${E(SUPPORT_EMAIL)}</a>`;const operator=`<p>${E(OPERATOR)}<br>${E(OPERATOR_ADDRESS)}<br>${E(SITE_DOMAIN)}<br>${contact}</p>`;if(kind==='privacy'){title='Privacy policy';body=`<p class="muted small">Last updated: 17 December 2026</p><h3>1. Data controller</h3><p>${E(OPERATOR)}, Switzerland<br>${contact}</p><p>For the postal address, see section 1 of the Terms &amp; guidelines.</p><h3>2. Information we process</h3><p>FoodDate processes your email address, account information, name, birthdate, gender, dating preferences, food and drink preferences, payment preferences, country, city, profile photos, swipes, matches, messages, meetup proposals, blocks and safety reports as applicable. We record recent activity while the app is open and display online or last seen status to eligible members. FoodDate+ members can see who liked them before matching. If you turn on Android notifications, FoodDate stores a device token and sends generic alerts through Firebase Cloud Messaging. You can disable them in Settings. City suggestions use GeoNames (geonames.org, CC BY 4.0), filtered and grouped by country. Dating preferences may reveal sensitive information about your sexual orientation.</p><h3>3. How we use your information</h3><p>We use this information to provide account access, create and display profiles, suggest potential dates, enable mutual matches, facilitate messaging and meetup planning, maintain safety and respond to support requests. FoodDate does not process restaurant payments. For optional FoodDate+ purchases, Stripe processes payment details. We use an account identifier, checkout reference and payment status to activate and manage access. This version does not include advertising, advertising trackers or precise GPS location collection. We do not sell personal data.</p><h3>4. Who can see your information</h3><p>Eligible members can see your dating profile. Your matches can see messages and meetup proposals you share with them. Your email is not displayed on your profile. Other members see your age, never your full birthdate. Profile photos are stored privately. Anyone with a temporary photo link can view it until it expires. Authorized service providers and personnel may process information as necessary to operate the service, investigate reports or comply with legal obligations.</p><h3>5. Storage and service providers</h3><p>FoodDate uses Supabase for live account authentication, application data and profile photo storage. The live app loads its Supabase client library from esm.sh. Website hosting and these providers may process technical connection data, including IP addresses. Supabase may use subprocessors to provide its services. See the <a href="https://supabase.com/legal/customer-resources/data-processing-addendum" target="_blank" rel="noopener noreferrer">Supabase Data Processing Addendum</a> and <a href="https://supabase.com/legal/privacy-resources/data-residency-and-transfers-faq" target="_blank" rel="noopener noreferrer">data residency and transfers information</a>. The project region, countries of processing and applicable transfer safeguards must be confirmed before public launch.</p>${''}<h3>6. Retention and deletion</h3><p>You can edit your profile or request permanent account deletion in Settings. Data is retained only for as long as necessary for the service, safety investigations, legal obligations or the establishment and defence of legal claims. Deletion is subject to successful backend processing and applicable legal retention requirements. Deleted data may remain in backups until the relevant backup retention period expires. Safety reports may be retained separately where necessary for investigation or legal obligations. The backup and safety report retention periods must be confirmed before public launch. Copies held independently by other members may remain.</p><h3>7. Your privacy rights</h3><p>Subject to applicable law, you may request access to your personal data, correction, deletion, a copy or transfer of your data where applicable, or object to or request restrictions on processing. You may withdraw consent where processing relies on consent. Send privacy requests to ${contact}. We may need to verify your identity. You may also contact the Swiss Federal Data Protection and Information Commissioner (FDPIC) at <a href="https://www.edoeb.admin.ch/" target="_blank" rel="noopener noreferrer">edoeb.admin.ch</a> or another competent authority.</p><h3>8. Changes and contact</h3><p>We will update this policy when our practices change and provide notice or request renewed consent where required. For questions or privacy requests, contact ${contact}.</p>`}else if(kind==='terms'){title='Terms & community guidelines';body=`<p class="muted small">Last updated: 16 December 2026</p><h3>1. Operator</h3>${operator}<h3>2. Eligibility and accounts</h3><p>FoodDate is for adults aged 18 and over. Provide accurate profile information and use only photos and content you have permission to share. Keep your login details secure.</p><h3>3. Dating and meetups</h3><p>FoodDate helps people discover potential dates and arrange food and drink meetups. A match or accepted meetup does not create an obligation to attend, pay for a meal or enter a relationship. Payment preferences refer only to ordinary food and drink expenses. FoodDate does not process restaurant payments or make restaurant reservations. Meet in public, communicate your boundaries and never share financial information with strangers. FoodDate does not guarantee the identity, conduct or availability of other members.</p><h3>4. Community standards</h3><p>Harassment, threats, hate speech, nudity, sexual exploitation, child sexual abuse or exploitation, scams, impersonation, spam, solicitation of paid sexual services and intellectual property infringement are prohibited. Do not publish another person's private information without permission.</p><h3>5. Safety and moderation</h3><p>Report violations from a profile or conversation. Block members to prevent further contact. FoodDate may investigate reports, remove prohibited content or restrict or terminate accounts for violations. Contact ${contact} for safety concerns, copyright complaints or requests to review moderation decisions.</p><h3>6. Account termination</h3><p>You may stop using FoodDate and delete your account through Settings. Any retention of information is governed by the privacy policy and applicable law.</p><h3>FoodDate+</h3><p>FoodDate+ is a one-time web purchase. The price, duration and daily allowance appear before checkout. Access begins after payment verification and does not renew automatically. The allowance resets at midnight UTC. Unused likes do not roll over. A refund ends FoodDate+ access. Contact ${contact} for purchase support.</p><h3>7. Applicable law</h3><p>These terms are governed by Swiss law, subject to mandatory consumer protections and other applicable legal rights. Nothing in these terms excludes liability or rights that cannot legally be excluded.</p><h3>8. Contact</h3><p>For questions about these terms, contact ${contact}.</p>`}else{title='Help & support';body=`<p>For account, privacy, safety and copyright concerns, contact ${contact}.</p><p>To report a member, use the menu on their profile or in chat. Include relevant details without sharing unnecessary private information.</p>`}dialog(`<h2>${title}</h2>${body}<button class="btn secondary full" data-action="close-dialog">Close</button>`)}
function settingsRow(label,action,value='',danger=false){return `<button class="setting-row ${danger?'danger':''}" data-action="${action}" data-value="${value}"><span>${label}</span><span aria-hidden="true">›</span></button>`}
const androidClient=nativeApp&&/Android/i.test(navigator.userAgent);
const pushCommand=action=>window.flutter_inappwebview.callHandler('fooddateNotifications',action);
function pushDevice(){
 try{const saved=JSON.parse(localStorage.getItem('fooddate-android'));return saved?.owner===user?.id?saved.token:null}catch{return null}
}
let pushBusy=false;
async function syncDevice(action){
 if(!androidClient||pushBusy||!user)return;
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
function androidSettings(){
 if(!androidClient)return '';
 return '<div class="settings-group"><h2>Notifications</h2>'+settingsRow(pushDevice()?'Turn off Android notifications':'Turn on Android notifications','push-toggle')+'<p class="muted small">Likes, new messages and confirmed dates. Reminders arrive 24 hours and 1 hour before a date.</p></div>';
}
function renderSettings(){root.innerHTML=`${top()}<main class="app settings"><div class="app-heading"><h1>Settings</h1></div><!--mobile-notice-->${planCard()}${androidSettings()}<div class="settings-group"><h2>Account</h2><p class="muted small">${E(user.email||'')}</p>${profile?settingsRow('Edit profile','edit'):''}${settingsRow('Change password','password')}</div><div class="settings-group"><h2>Privacy & safety</h2>${settingsRow('Blocked accounts','blocked')}${settingsRow('Privacy policy','legal','privacy')}${settingsRow('Terms & community guidelines','legal','terms')}${settingsRow('Help & support','legal','support')}</div><div class="settings-group"><h2>Account management</h2>${settingsRow('Sign out','logout')}${settingsRow('Delete account permanently','delete-account','',true)}</div></main>`}
async function rpc(name,args={}){const {data,error:e}=await db.rpc(name,args);if(e)throw e;return data}
function targetPerson(){return page==='matches'?matches.find(m=>m.id===currentMatch)?.person:candidates[candidateIndex]}
function safetyMenu(){safetyTarget=targetPerson();if(!safetyTarget)return;dialog(`<h2>${E(safetyTarget.name)}</h2>${settingsRow('Report profile or conversation','report')}${settingsRow('Block this person','block','',true)}${page==='matches'?settingsRow('Remove match','unmatch'):''}<button class="btn secondary full" data-action="close-dialog">Cancel</button>`)}
async function blockPerson(){const p=safetyTarget;if(!p)return;await rpc('block_person',{target_id:p.id});closeDialog();await navigate(page==='matches'?'matches':'discover');toast('Account blocked.')}
async function blockedList(){const list=await rpc('blocked_people');dialog(`<h2>Blocked accounts</h2>${list.length?list.map(p=>`<div class="setting-row"><span>${E(p.name)}</span><button class="btn ghost" data-action="unblock" data-value="${E(p.id)}">Unblock</button></div>`).join(''):'<p>No blocked accounts.</p>'}<button class="btn secondary full" data-action="close-dialog">Close</button>`)}
async function deleteAccount(password){{const {data,error:err}=await db.functions.invoke('delete-account',{body:{confirm:true,password}});if(err||!data?.deleted)throw Error('Account deletion could not finish. Please retry or contact support.');if(androidClient){localStorage.removeItem('fooddate-android');await pushCommand('disable').catch(()=>{})}await db.auth.signOut({scope:'local'})}clearAlerts();stopPoll();user=null;profile=null;draft=null;matches=[];messages=[];candidates=[];currentMatch=null;editing=false;page='discover';closeDialog();renderAuth();toast('Account deleted.')}

document.addEventListener('input',e=>{const c=e.target.dataset.credential;if(c)credentials[c]=c==='consent'?e.target.checked:e.target.value;if(e.target.dataset.field&&e.target.matches('input,textarea,select')&&draft)setDraft(e.target.dataset.field,e.target.value)});
document.addEventListener('change',async e=>{if(e.target.id==='birthdate'&&draft)setDraft('birthdate',e.target.value);if(e.target.id==='photo-input'){try{await uploadPhoto(e.target.files[0])}catch(err){error(err.message)}}});
document.addEventListener('keydown',e=>{if(e.target.matches('.photo-slot[data-action]')&&['Enter',' '].includes(e.key)){e.preventDefault();e.target.click()}if(e.key==='Escape'&&overlay.innerHTML)closeDialog()});
document.addEventListener('click',async e=>{const b=e.target.closest('[data-action]');if(!b)return;const a=b.dataset.action,v=b.dataset.value;try{switch(a){case'reveal':{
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
case'starter':{
 const field=document.querySelector('#chat-form input');
 if(field){if(!field.value.trim())field.value=b.textContent;field.focus()}
 break}
case'retry-init':b.disabled=true;if(nativeApp)await init();else location.reload();break;
case'premium':await openPremium();break;case'buy-premium':await buyPremium(b);break;case'propose-meetup':proposeMeetup();break;case'meetup-response':b.disabled=true;try{await respondMeetup(b.dataset.id,v)}finally{b.disabled=false}break;case'settings':if(!user||!profile||editing)break;stopPoll();page='settings';renderSettings();await fetchQuota();await checkCheckout();if(page==='settings'&&user)renderSettings();break;case'start-signup':startSignup();break;case'exit-setup':if(setupBusy)break;if(signupOpen&&!user){signupOpen=false;credentials={email:'',password:'',consent:false};draft=null;renderAuth();window.scrollTo(0,0)}else if(user&&!profile)await logout();break;case'legal':legal(v);break;case'safety':safetyMenu();break;case'block':dialog(`<h2>Block ${E(safetyTarget.name)}?</h2><p>You will no longer see each other in discovery or be able to chat. Existing matches and messages are removed.</p><button class="btn full" data-action="confirm-block">Block account</button><button class="btn secondary full" data-action="close-dialog">Cancel</button>`);break;case'confirm-block':b.disabled=true;try{await blockPerson()}finally{b.disabled=false}break;case'blocked':await blockedList();break;case'unblock':await rpc('unblock_person',{target_id:v});await blockedList();break;case'report':dialog(`<h2>Report ${E(safetyTarget.name)}</h2><p>${'Your report is sent to the moderation queue.'}</p><form id="report-form"><div class="field"><label for="reason">Reason</label><select id="reason" name="reason" required>${reasonOptions.map(x=>`<option>${E(x)}</option>`).join('')}</select></div><div class="field"><label for="details">Details (optional)</label><textarea id="details" name="details" maxlength="2000"></textarea></div><button class="btn full" type="submit">Submit report</button><button type="button" class="btn secondary full" data-action="close-dialog">Cancel</button></form>`);break;case'delete-account':dialog(`<h2>Permanently delete your account?</h2><p>Your profile, photos, matches, messages, meetup proposals and login will be deleted. This cannot be undone. Safety reports may be retained where necessary.</p><form id="delete-form">${'<div class="field"><label for="delete-password">Confirm password</label><input id="delete-password" name="password" type="password" required autocomplete="current-password"></div>'}<label class="consent"><input type="checkbox" required> I understand this action is permanent.</label><button class="btn full" type="submit">Delete my account</button><button type="button" class="btn secondary full" data-action="close-dialog">Cancel</button></form>`);break;case'password':dialog(`<h2>Change password</h2><form id="password-form"><div class="field"><label for="old-password">Current password</label><input id="old-password" name="old" type="password" autocomplete="current-password" required></div><div class="field"><label for="new-password">New password</label><input id="new-password" name="new" type="password" autocomplete="new-password" minlength="8" required></div><button class="btn full" type="submit">Update password</button><button type="button" class="btn secondary full" data-action="close-dialog">Cancel</button></form>`);break;case'auth-tab':authTab=v;renderAuth();break;case'push-toggle':b.disabled=true;try{await syncDevice(pushDevice()?'disable':'enable');if(page==='settings'&&user)renderSettings()}finally{b.disabled=false}break;case'logout':await logout();break;case'choice':setDraft(b.dataset.field,v);b.closest('.choice').querySelectorAll('button').forEach(el=>{const active=el===b;el.classList.toggle('selected',active);el.setAttribute('aria-pressed',String(active))});break;case'photo':if(setupBusy||photoBusy)break;photoSlot=+b.dataset.index;document.getElementById('photo-input').click();break;case'remove-photo':if(setupBusy||photoBusy)break;draft.photos.splice(+b.dataset.index,1);renderSetup();break;case'alerts':{
 b.disabled=true;const ok=await refreshAlerts();b.disabled=false;
 if(!user||!profile||editing)break;
 if(ok)showAlerts();else toast('Couldn’t refresh notifications. Try again.');break}
case'alert-open':closeDialog();if(v==='likes')await navigate('likes');else{await navigate('matches');if(page==='matches'&&matches.some(m=>m.id===v))await openMatch(v)}break;
case'location':filterDialog();break;case'clear-location':await applyFilters();break;case'nav':if(!loading)await navigate(v);break;case'edit':closeDialog();editing=true;draft=structuredClone(profile);step=0;renderSetup();window.scrollTo(0,0);break;case'cancel-edit':editing=false;draft=structuredClone(profile);page='settings';renderSettings();window.scrollTo(0,0);break;case'photo-index':showPhoto(+b.dataset.index);break;case'photo-prev':showPhoto(photoIndex-1);break;case'photo-next':showPhoto(photoIndex+1);break;case'swipe':await swipe(v);break;case'refresh':{
 b.disabled=true;const label=b.textContent;b.textContent='Checking…';
 try{await loadCandidates();if(page==='discover'&&user&&!editing){renderDiscover();}}
 finally{b.disabled=false;b.textContent=label}break}case'close-dialog':closeDialog();break;case'match-chat':closeDialog();await navigate('matches');await openMatch(v);break;case'open-match':await openMatch(v);break;case'close-chat':currentMatch=null;generation++;messages=[];renderMatches();break;case'unmatch':dialog(`<h2>Remove this match?</h2><p>Your conversation will be deleted for both people. You won’t be able to undo this.</p><button class="btn full" data-action="confirm-unmatch">Remove match</button><button class="btn secondary full" data-action="close-dialog">Cancel</button>`);break;case'confirm-unmatch':b.disabled=true;try{await removeMatch()}finally{b.disabled=false}break}}catch(err){error(err.message||'Something went wrong.')}});
document.addEventListener('submit',async e=>{e.preventDefault();const form=e.target;const btn=form.querySelector('button[type=submit]');if(btn?.disabled)return;if(btn)btn.disabled=true;try{if(form.id==='location-form'){await applyFilters(form)}else if(form.id==='setup-form'){if(setupBusy||photoBusy){error('Please finish adding your photo first.');return}const invalid=validateSetup();if(invalid){setupError(...invalid);return}error('');setupBusy=true;try{if(signupOpen&&!user)await createAccount();else await saveProfile();window.scrollTo(0,0)}finally{setupBusy=false}}else if(form.id==='auth-form')await authSubmit(form);else if(form.id==='meetup-form'){await submitMeetup(form)}else if(form.id==='delete-form'){await deleteAccount(String(new FormData(form).get('password')||''))}else if(form.id==='report-form'){const f=new FormData(form);const r={target_id:safetyTarget.id,reason:String(f.get('reason')),details:String(f.get('details')),related_match:page==='matches'?currentMatch:null};await rpc('report_person',r);dialog(`<h2>Report ${'submitted'}</h2><p>${'Your report is in the moderation queue.'} You can also block this member.</p><button class="btn full" data-action="block">Block member</button><button class="btn secondary full" data-action="close-dialog">Close</button>`)}else if(form.id==='password-form'){const f=new FormData(form),old=String(f.get('old')),next=String(f.get('new'));{const {error:e}=await db.auth.signInWithPassword({email:user.email,password:old});if(e)throw Error('Incorrect current password.');const {error:err}=await db.auth.updateUser({password:next});if(err)throw err}closeDialog();toast('Password updated.')}else if(form.id==='chat-form'){const body=String(new FormData(form).get('message')).trim();const id=currentMatch;if(!body||!id)return;{const {error:e}=await db.from('messages').insert({match_id:id,sender:user.id,body});if(e)throw e}form.reset();await loadMessages(id);renderMessages(true)}}catch(err){error(err.message||'Something went wrong.')}finally{if(btn)btn.disabled=false}});
let initAttempt=0;
async function init(){try{{const sdk='https://esm.sh/@supabase/supabase-js@2';const {createClient}=await Promise.race([import(initAttempt++?sdk+'?retry='+initAttempt:sdk),new Promise((_,reject)=>setTimeout(()=>reject(Error('Network timeout')),12000))]);db=createClient(SUPABASE_URL,SUPABASE_KEY);const {data,error:e}=await db.auth.getSession();if(e)throw e;user=data.session?.user||null}if(user){await loadProfile();await handleReturn().catch(()=>toast('Check Settings for your current plan.'))}else renderAuth() }catch(e){
 stopPoll();user=null;profile=null;
 root.innerHTML='<main class="auth"><section class="status-panel" role="alert"><h2>FoodDate couldn’t load</h2><p>Check your connection and try again.</p><button class="btn" data-action="retry-init">Try again</button></section></main>';
}}init();
</script></body></html>
''';
