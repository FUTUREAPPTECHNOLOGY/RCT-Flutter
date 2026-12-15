import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

const String nafathPlayStoreUrl =
    'https://play.google.com/store/apps/details?id=sa.gov.nic.myid';
const String nafathAppStoreUrl = 'https://apps.apple.com/app/id1598909871';

/// "Download the Nafath app" caption with App Store and Google Play badges.
class NafathStoreBadges extends StatelessWidget {
  final String caption;

  const NafathStoreBadges({Key? key, required this.caption}) : super(key: key);

  Future<void> _open(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          caption,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: Colors.grey.shade600,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _Badge(
              apple: true,
              onTap: () => _open(nafathAppStoreUrl),
            ),
            const SizedBox(width: 12),
            _Badge(
              apple: false,
              onTap: () => _open(nafathPlayStoreUrl),
            ),
          ],
        ),
      ],
    );
  }
}

class _Badge extends StatelessWidget {
  final bool apple;
  final VoidCallback onTap;

  const _Badge({required this.apple, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: apple ? 'App Store' : 'Google Play',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: Colors.grey.shade500, width: 0.8),
          ),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (apple)
                  const Icon(Icons.apple, color: Colors.white, size: 26)
                else
                  const SizedBox(
                    width: 22,
                    height: 24,
                    child: CustomPaint(painter: _PlayPainter()),
                  ),
                const SizedBox(width: 7),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      apple ? 'Download on the' : 'GET IT ON',
                      style: const TextStyle(
                          color: Colors.white, fontSize: 8, height: 1.1),
                    ),
                    Text(
                      apple ? 'App Store' : 'Google Play',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        height: 1.1,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayPainter extends CustomPainter {
  const _PlayPainter();

  @override
  void paint(Canvas canvas, Size size) {
    Offset p(double x, double y) =>
        Offset(x / 24 * size.width, y / 24 * size.height);
    final a = p(1, 1), b = p(1, 23), c = p(13, 12);
    final d = p(17, 9.1), e = p(17, 14.9), f = p(22.5, 12);

    void fill(List<Offset> pts, Color color) => canvas.drawPath(
        Path()..addPolygon(pts, true), Paint()..color = color);

    fill([a, b, c], const Color(0xFF00A0FF));
    fill([a, d, c], const Color(0xFF00E676));
    fill([d, f, e, c], const Color(0xFFFFD500));
    fill([b, c, e], const Color(0xFFFF3A44));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
