import 'package:material_ui/material_ui.dart';

import 'theme.dart';

class PhoneShell extends StatelessWidget {
  final Widget child;
  final bool expand;

  const PhoneShell({
    super.key,
    required this.child,
    this.expand = true,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite && constraints.maxWidth < 480
            ? constraints.maxWidth
            : 480.0;
        return Align(
          alignment: Alignment.topCenter,
          heightFactor: expand ? null : 1,
          child: SizedBox(
            width: width,
            height: expand && constraints.hasBoundedHeight ? constraints.maxHeight : null,
            child: child,
          ),
        );
      },
    );
  }
}

class SurfaceCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  const SurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final card = Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );

    if (onTap == null) return card;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: card,
      ),
    );
  }
}

class TestLocationBanner extends StatelessWidget {
  final String message;

  const TestLocationBanner({
    super.key,
    this.message = 'Test mode: diner and runner are at the same restaurant location.',
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.lightGreen,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        message,
        style: const TextStyle(
          color: AppTheme.darkGreen,
          fontWeight: FontWeight.w700,
          fontSize: 12,
        ),
      ),
    );
  }
}

class ErrorPanel extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;

  const ErrorPanel({
    super.key,
    required this.message,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppTheme.textDark, height: 1.4),
          ),
          if (onRetry != null) ...[
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: onRetry,
              child: const Text('Try again'),
            ),
          ],
        ],
      ),
    );
  }
}

class StatusPill extends StatelessWidget {
  final String label;
  final Color color;
  final Color background;

  const StatusPill({
    super.key,
    required this.label,
    this.color = AppTheme.darkGreen,
    this.background = AppTheme.lightGreen,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

const double kConvenienceFee = 12;
const double kBookingFee = 2;
const double kServiceFee = kConvenienceFee + kBookingFee;

String money(num value) => 'RM${value.toStringAsFixed(2)}';

String prettyStatus(String raw) {
  const labels = {
    'pending_payment': 'Awaiting payment',
    'paid': 'Paid',
    'awaiting_restaurant': 'Waiting for restaurant',
    'matching': 'Finding a runner',
    'runner_assigned': 'Runner assigned',
    'runner_checked_in': 'Runner checked in',
    'runner_seated': 'Restaurant coordinating',
    'restaurant_acknowledged': 'Restaurant acknowledged',
    'ready_for_handoff': 'Ready for handoff',
    'handoff_pending': 'Handoff in progress',
    'completed': 'Completed',
    'cancelled': 'Cancelled',
    'cannot_fulfil': 'Cannot fulfil',
    'no_show': 'No-show',
    'disputed': 'Dispute open',
    'expired': 'Expired',
    'available': 'Available',
    'accepted': 'Accepted',
    'checked_in': 'Checked in',
    'seated': 'Coordinating',
    'ordered': 'Ready for handoff',
    'pending': 'Refund pending',
    'refunded': 'Refunded',
    'failed': 'Refund failed',
    'not_applicable': 'No refund needed',
    'queue_relay': 'Queue Relay',
    'preorder_relay': 'Pre-order Relay',
  };
  if (labels.containsKey(raw)) return labels[raw]!;
  return raw
      .replaceAll('_', ' ')
      .split(' ')
      .where((part) => part.isNotEmpty)
      .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
      .join(' ');
}

String serviceLabel(String? serviceType) {
  return serviceType == 'preorder_relay' ? 'Pre-order Relay' : 'Queue Relay';
}
