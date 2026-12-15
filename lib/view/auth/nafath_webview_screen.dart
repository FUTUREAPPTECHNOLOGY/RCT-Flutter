import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rct/constants/constants.dart';
import 'package:rct/generated/l10n.dart';
import 'package:rct/view-model/services/nafath_api.dart';
import 'package:rct/view-model/services/nafath_logger.dart';
import 'package:rct/view-model/services/nafath_session_store.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

const String _tag = 'NafathWebView';

const Duration _statusPollInterval = Duration(seconds: 4);
const Duration _statusPollTimeout = Duration(minutes: 5);

/// How long the first page may take before we stop showing a blank screen.
const Duration _pageLoadTimeout = Duration(seconds: 30);

/// Overall limit for the user to approve, measured from when the page opens.
const Duration _sessionTimeout = Duration(minutes: 5);

const int _maxStatusErrors = 3;

/// Schemes that open the Nafath app instead of loading in the WebView.
const Set<String> _nafathAppSchemes = {'nic', 'nafath'};

enum _Phase { loading, ready, finalizing, failed }

class NafathWebViewResult {
  final bool authenticated;
  final String? errorMessage;

  const NafathWebViewResult.success()
      : authenticated = true,
        errorMessage = null;

  const NafathWebViewResult.failure(this.errorMessage)
      : authenticated = false;
}

/// Hosts the Nafath (IAM) authorization page.
///
/// Completion is detected by watching for the identity provider redirecting
/// back to our own host. The status endpoint is then polled until the backend
/// reports success or failure.
class NafathWebViewScreen extends StatefulWidget {
  final NafathSessionResponse session;
  final String locale;
  final NafathApi? api;

  const NafathWebViewScreen({
    Key? key,
    required this.session,
    this.locale = 'ar',
    this.api,
  }) : super(key: key);

  @override
  State<NafathWebViewScreen> createState() => _NafathWebViewScreenState();
}

class _NafathWebViewScreenState extends State<NafathWebViewScreen>
    with WidgetsBindingObserver {
  late final NafathApi _api = widget.api ?? NafathApi();
  late final WebViewController _controller;
  late NafathSessionResponse _session;

  _Phase _phase = _Phase.loading;
  int _progress = 0;
  String? _errorMessage;
  bool _handled = false;
  bool _returnHandled = false;
  bool _completing = false;
  bool _firstPageShown = false;
  bool _statusInFlight = false;
  int _statusErrors = 0;
  Timer? _timeoutTimer;
  Timer? _loadTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session = widget.session;
    _controller = _buildController();
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timeoutTimer?.cancel();
    _loadTimer?.cancel();
    NafathLog.info(_tag, 'disposed');
    super.dispose();
  }

  // ---------------------------------------------------------------- lifecycle

  Future<void> _start() async {
    NafathLog.info(
      _tag,
      'starting → requestId=${NafathLog.mask(_session.requestId)}, '
      'url=${NafathLog.url(_session.nafathUrl)}',
    );

    // A stale identity-provider cookie would silently skip authentication on a
    // second attempt, which is wrong on a shared device.
    try {
      await WebViewCookieManager().clearCookies();
      NafathLog.info(_tag, 'cleared webview cookies');
    } catch (error, stackTrace) {
      NafathLog.error(_tag, 'could not clear cookies', error, stackTrace);
    }

    if (!mounted) return;
    _firstPageShown = false;
    _startLoadWatchdog();
    _scheduleTimeout(_sessionTimeout);
    await _controller.loadRequest(Uri.parse(_session.nafathUrl));
  }

  /// A page that never loads leaves a blank WebView for about a minute before
  /// the OS reports a timeout. Give up sooner and show the retry screen.
  void _startLoadWatchdog() {
    _loadTimer?.cancel();
    _loadTimer = Timer(_pageLoadTimeout, () {
      if (!mounted || _handled || _firstPageShown) return;
      NafathLog.warn(
        _tag,
        'first page did not load within ${_pageLoadTimeout.inSeconds}s',
      );
      _fail(S.of(context).nafathUnavailable);
    });
  }

  void _scheduleTimeout(Duration after) {
    _timeoutTimer?.cancel();
    NafathLog.info(_tag, 'timeout in ${after.inSeconds}s');
    _timeoutTimer = Timer(after, () {
      if (_handled || _completing || !mounted) return;
      _finishWithFailure(S.of(context).nafathExpired);
    });
  }

  // ------------------------------------------------------------- the webview

  WebViewController _buildController() {
    return WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _onNavigationRequest,
          onProgress: _onProgress,
          onPageStarted: (url) {
            NafathLog.info(_tag, 'page started ${NafathLog.url(url)}');
          },
          onPageFinished: (url) {
            NafathLog.info(_tag, 'page finished ${NafathLog.url(url)}');
            _loadTimer?.cancel();
            if (!mounted || _handled) return;
            setState(() {
              _firstPageShown = true;
              if (_phase == _Phase.loading) _phase = _Phase.ready;
            });
          },
          onUrlChange: (change) {
            NafathLog.info(_tag, 'url changed ${NafathLog.url(change.url)}');
            // Safety net: some redirects (JS driven, or a server 302 chain on
            // iOS) can surface here without a navigation request we can veto.
            final uri = Uri.tryParse(change.url ?? '');
            if (uri != null && _isReturnUrl(uri)) {
              _handleReturn(uri, source: 'onUrlChange');
            }
          },
          onWebResourceError: (error) {
            NafathLog.warn(
              _tag,
              'resource error code=${error.errorCode} type=${error.errorType} '
              'mainFrame=${error.isForMainFrame} '
              'url=${NafathLog.url(error.url)} — ${error.description}',
            );
            if (error.isForMainFrame == true && !_handled) {
              _fail(S.of(context).nafathFailed);
            }
          },
          onHttpError: (error) {
            NafathLog.warn(
              _tag,
              'http error ${error.response?.statusCode} on '
              '${NafathLog.url(error.request?.uri.toString())}',
            );
          },
        ),
      );
  }

  void _onProgress(int progress) {
    if (!mounted || _handled) return;
    // Once the page is mostly drawn, stop covering it and stop the watchdog,
    // even if the page keeps loading some resource for a while.
    if (progress >= 50 && !_firstPageShown) _loadTimer?.cancel();
    setState(() {
      _progress = progress;
      if (progress >= 50) _firstPageShown = true;
      if (progress < 100 && _phase == _Phase.ready) _phase = _Phase.loading;
    });
  }

  NavigationDecision _onNavigationRequest(NavigationRequest request) {
    final uri = Uri.tryParse(request.url);
    if (uri == null) {
      NafathLog.warn(_tag, 'blocked unparseable navigation');
      return NavigationDecision.prevent;
    }

    if (_isReturnUrl(uri)) {
      NafathLog.info(
        _tag,
        'intercepted return redirect → ${NafathLog.url(request.url)}',
      );
      _handleReturn(uri, source: 'onNavigationRequest');
      return NavigationDecision.prevent;
    }

    // The IAM page links to the Nafath app with a custom scheme. Hand those
    // to the OS instead of dropping them.
    if (_nafathAppSchemes.contains(uri.scheme.toLowerCase())) {
      NafathLog.info(_tag, 'opening Nafath app via ${uri.scheme}://');
      unawaited(_openNafathApp(uri));
      return NavigationDecision.prevent;
    }

    // The host allowlist guards top-level navigation. Sub-frames and blank
    // pages cannot take over the screen, and blocking them can leave the
    // login page half drawn.
    final isHttp = uri.scheme == 'http' || uri.scheme == 'https';
    if (request.isMainFrame &&
        isHttp &&
        !nafathAllowedHosts.contains(uri.host.toLowerCase())) {
      NafathLog.warn(
        _tag,
        'blocked navigation to unexpected host "${uri.host}"',
      );
      return NavigationDecision.prevent;
    }

    NafathLog.info(
      _tag,
      'navigating ${request.isMainFrame ? 'main' : 'sub'} '
      '${NafathLog.url(request.url)}',
    );
    return NavigationDecision.navigate;
  }

  bool _isReturnUrl(Uri uri) {
    return isNafathReturnUrl(uri);
  }

  Future<void> _openNafathApp(Uri uri) async {
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened) NafathLog.warn(_tag, 'Nafath app did not open');
    } catch (error) {
      NafathLog.warn(_tag, 'could not open Nafath app: $error');
    }
  }

  // ------------------------------------------------------------- completion

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_checkOnResume());
  }

  /// The user approved in the Nafath app and came back. The page may have been
  /// suspended in the background and never redirect, so ask the backend once.
  Future<void> _checkOnResume() async {
    if (_handled || _completing || _returnHandled) return;
    if (_phase == _Phase.failed) return;
    NafathLog.info(_tag, 'app resumed before redirect, checking status once');
    try {
      final status = await _checkStatusOnce();
      if (status == null || !mounted || _handled || _returnHandled) return;
      // Anything else (pending, unknown) means "keep waiting on the page".
      if (status.isSuccess || status.isFailure) {
        await _applyTerminalStatus(status);
      }
    } catch (error) {
      NafathLog.warn(_tag, 'resume status check failed: $error');
    }
  }

  /// One status request at a time. The backend may return `success` only once,
  /// so two overlapping calls could lose it. Returns null if one is running.
  Future<NafathStatusResponse?> _checkStatusOnce() async {
    if (_statusInFlight) return null;
    _statusInFlight = true;
    try {
      final status = await _api.checkStatus(_session.requestId);
      NafathLog.info(
        _tag,
        'status=${status.status} hasToken=${status.token != null} '
        'userKeys=[${status.user?.keys.join(', ') ?? ''}]',
      );
      return status;
    } finally {
      _statusInFlight = false;
    }
  }

  /// Called once, when the identity provider hands control back to our host.
  void _handleReturn(Uri uri, {required String source}) {
    if (_handled || _completing || _returnHandled) return;
    _returnHandled = true;
    final local = S.of(context);

    // The exact shape of this callback is owned by the backend. Logging the
    // parameter names (never the values) is what lets us tighten the match
    // later from "any rctapp.com URL" to the precise path.
    NafathLog.info(
      _tag,
      'RETURN DETECTED via $source → path="${uri.path}" '
      'queryKeys=[${NafathLog.queryKeys(uri)}]',
    );

    if (mounted) {
      setState(() {
        _phase = _Phase.finalizing;
        _errorMessage = null;
      });
    }

    // If the callback already states the outcome, trust it over a round trip.
    final declared = _declaredFailure(uri);
    if (declared != null) {
      NafathLog.warn(_tag, 'callback declared failure: $declared');
      _finishWithFailure(local.nafathFailed);
      return;
    }

    _scheduleTimeout(_statusPollTimeout);
    unawaited(_pollStatus());
  }

  Future<void> _pollStatus() async {
    try {
      while (mounted && !_handled && !_completing) {
        NafathStatusResponse? status;
        try {
          status = await _checkStatusOnce();
          _statusErrors = 0;
        } on NafathException catch (error) {
          // One dropped request should not fail a login the user approved.
          _statusErrors++;
          NafathLog.warn(
            _tag,
            'status check failed ($_statusErrors/$_maxStatusErrors): '
            '${error.message}',
          );
          if (_statusErrors >= _maxStatusErrors) {
            _fail(error.message);
            return;
          }
        }

        if (status == null || status.isPending) {
          await Future<void>.delayed(_statusPollInterval);
          continue;
        }

        await _applyTerminalStatus(status);
        return;
      }
    } catch (error, stackTrace) {
      NafathLog.error(_tag, 'status polling failed', error, stackTrace);
      if (mounted) _fail(S.of(context).nafathFailed);
    }
  }

  /// Handles a status that is final: saves the session and leaves the screen
  /// on success, or reports the failure.
  Future<void> _applyTerminalStatus(NafathStatusResponse status) async {
    if (_handled || _completing) return;
    final local = S.of(context);

    if (status.isFailure) {
      final message = status.message?.trim();
      _finishWithFailure(
        message != null && message.isNotEmpty
            ? message
            : status.reason?.toLowerCase() == 'timeout'
                ? local.nafathExpired
                : local.nafathFailed,
      );
      return;
    }

    if (!status.isSuccess) {
      _finishWithFailure(local.nafathFailed);
      return;
    }

    // From here nothing else may end the screen: a late `failure` from another
    // call must not override a login that already succeeded.
    _completing = true;
    _timeoutTimer?.cancel();
    _loadTimer?.cancel();
    if (mounted) setState(() => _phase = _Phase.finalizing);
    try {
      await NafathSessionStore.persist(status);
    } catch (error, stackTrace) {
      NafathLog.error(_tag, 'could not save session', error, stackTrace);
      _completing = false;
      _fail(local.nafathFailed);
      return;
    }
    if (!mounted || _handled) return;
    _handled = true;
    NafathLog.info(_tag, 'login complete');
    Navigator.of(context).pop(const NafathWebViewResult.success());
  }

  String? _declaredFailure(Uri uri) {
    final params = uri.queryParameters;
    final error = params['error'] ?? params['error_code'];
    if (error != null && error.isNotEmpty) return error;
    final status = params['status']?.toLowerCase();
    if (status != null &&
        status.isNotEmpty &&
        status != 'success' &&
        status != 'ok') {
      return status;
    }
    return null;
  }

  void _fail(String message) {
    if (!mounted || _handled || _completing) return;
    _handled = true;
    _timeoutTimer?.cancel();
    _loadTimer?.cancel();
    setState(() {
      _phase = _Phase.failed;
      _errorMessage = message;
    });
  }

  void _finishWithFailure(String message) {
    if (!mounted || _handled || _completing) return;
    _handled = true;
    _timeoutTimer?.cancel();
    _loadTimer?.cancel();
    NafathLog.warn(_tag, 'flow failed');
    Navigator.of(context).pop(NafathWebViewResult.failure(message));
  }

  Future<void> _retry() async {
    NafathLog.info(_tag, 'retrying with a fresh session');
    setState(() {
      _phase = _Phase.loading;
      _errorMessage = null;
      _progress = 0;
      _handled = false;
      _returnHandled = false;
      _completing = false;
      _statusErrors = 0;
      _firstPageShown = false;
    });

    try {
      final session = await _api.createSession(locale: widget.locale);
      if (!mounted) return;
      _session = session;
      await _start();
    } on NafathException catch (error) {
      _fail(error.message);
    } catch (error, stackTrace) {
      NafathLog.error(_tag, 'retry failed', error, stackTrace);
      if (mounted) _fail(S.of(context).nafathFailed);
    }
  }

  void _cancel() {
    NafathLog.info(_tag, 'cancelled by user');
    _handled = true;
    _timeoutTimer?.cancel();
    Navigator.of(context).pop();
  }

  // ------------------------------------------------------------------- view

  @override
  Widget build(BuildContext context) {
    final local = S.of(context);
    final isTerminal = _phase == _Phase.failed;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          title: Text(local.nafathTitle),
          backgroundColor: Colors.white,
          foregroundColor: Colors.black,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.close),
            tooltip: local.nafathCancel,
            onPressed: _cancel,
          ),
          // A thin, determinate bar that disappears once the page is up —
          // instead of a spinner that never stops.
          bottom: _phase == _Phase.loading
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: LinearProgressIndicator(
                    value: _progress == 0 ? null : _progress / 100,
                    minHeight: 2,
                    backgroundColor: Colors.grey.shade200,
                  ),
                )
              : null,
        ),
        body: Stack(
          children: [
            // Removed (not just hidden) on failure: a native web view can stay
            // painted over Flutter widgets and hide the error screen.
            if (!isTerminal) WebViewWidget(controller: _controller),
            if (_phase == _Phase.loading && !_firstPageShown)
              const Positioned.fill(
                child: ColoredBox(
                  color: Colors.white,
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
            if (_phase == _Phase.finalizing) _buildFinalizingOverlay(local),
            if (isTerminal) _buildTerminalView(local),
          ],
        ),
      ),
    );
  }

  Widget _buildFinalizingOverlay(S local) {
    return Positioned.fill(
      child: Container(
        color: Colors.white,
        alignment: Alignment.center,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 20),
            Text(
              local.nafathCompleting,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTerminalView(S local) {
    return Positioned.fill(
      child: Container(
        color: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.error_outline,
              size: 48,
              color: Colors.grey.shade500,
            ),
            const SizedBox(height: 16),
            Text(
              _errorMessage ?? local.nafathFailed,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _retry,
                style: ElevatedButton.styleFrom(
                  backgroundColor: primaryColor,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: Text(local.nafathRetry),
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: _cancel,
              child: Text(
                local.nafathCancel,
                style: TextStyle(color: Colors.grey.shade700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
