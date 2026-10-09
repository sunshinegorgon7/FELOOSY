part of 'home_screen.dart';

// ---------------------------------------------------------------------------
// First-launch consent overlay (privacy → optional SMS opt-in)
// ---------------------------------------------------------------------------

enum _ConsentStep { privacy, smsOptIn, tourOffer }

class _ConsentFlow extends StatefulWidget {
  final void Function(bool smsEnabled, bool wantsTour) onComplete;
  final VoidCallback onViewPolicy;

  const _ConsentFlow({
    required this.onComplete,
    required this.onViewPolicy,
  });

  @override
  State<_ConsentFlow> createState() => _ConsentFlowState();
}

class _ConsentFlowState extends State<_ConsentFlow> {
  _ConsentStep _step = _ConsentStep.privacy;
  bool _smsEnabled = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accentColor = AppTheme.primaryText(cs);
    final l10n = context.l10n;

    return Material(
      color: AppTheme.deepNimbus.withValues(alpha: 0.72),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
            child: Container(
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(24),
              ),
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
              child: switch (_step) {
                _ConsentStep.privacy =>
                    _buildPrivacyStep(context, cs, tt, accentColor, l10n),
                _ConsentStep.smsOptIn =>
                    _buildSmsStep(context, cs, tt, accentColor, l10n),
                _ConsentStep.tourOffer =>
                    _buildTourStep(context, cs, tt, accentColor, l10n),
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPrivacyStep(BuildContext context, ColorScheme cs,
      TextTheme tt, Color accentColor, AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(Icons.shield_outlined, size: 22, color: accentColor),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                l10n.consentTitle,
                style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        _ConsentBullet(
          icon: Icons.phone_android_outlined,
          title: l10n.consentDataTitle,
          body: l10n.consentDataBody,
        ),
        const SizedBox(height: 12),
        _ConsentBullet(
          icon: Icons.cloud_upload_outlined,
          title: l10n.consentBackupTitle,
          body: l10n.consentBackupBody,
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: widget.onViewPolicy,
                child: Text(l10n.consentReadPolicy),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                onPressed: () {
                  if (Platform.isAndroid) {
                    setState(() => _step = _ConsentStep.smsOptIn);
                  } else {
                    setState(() => _step = _ConsentStep.tourOffer);
                  }
                },
                child: Text(l10n.consentAccept),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSmsStep(BuildContext context, ColorScheme cs,
      TextTheme tt, Color accentColor, AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(Icons.sms_outlined, size: 22, color: accentColor),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                l10n.smsOptInTitle,
                style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          l10n.smsOptInBody,
          style: tt.bodyMedium?.copyWith(
            color: cs.onSurfaceVariant,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () {
                  setState(() => _step = _ConsentStep.tourOffer);
                },
                child: Text(l10n.smsOptInSkip),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: FilledButton(
                onPressed: () async {
                  final status = await Permission.sms.request();
                  _smsEnabled = true;
                  if (mounted) {
                    setState(() => _step = _ConsentStep.tourOffer);
                  }
                  if (status.isGranted && context.mounted) {
                    BatteryOptimization.promptIfNeeded(context);
                  }
                },
                child: Text(l10n.smsOptInEnable),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTourStep(BuildContext context, ColorScheme cs,
      TextTheme tt, Color accentColor, AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(Icons.explore_outlined, size: 22, color: accentColor),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                l10n.tourOfferTitle,
                style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          l10n.tourOfferBody,
          style: tt.bodyMedium?.copyWith(
            color: cs.onSurfaceVariant,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => widget.onComplete(_smsEnabled, false),
                child: Text(l10n.tourOfferSkip),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: FilledButton(
                onPressed: () => widget.onComplete(_smsEnabled, true),
                child: Text(l10n.tourOfferYes),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ConsentBullet extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;

  const _ConsentBullet({
    required this.icon,
    required this.title,
    required this.body,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accentColor = AppTheme.primaryText(cs);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: cs.primary.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 17, color: accentColor),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: tt.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                body,
                style: tt.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
