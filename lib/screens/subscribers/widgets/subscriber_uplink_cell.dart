import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/util/bidi.dart';
import '../../../models/subscriber.dart';
import '../../../services/subscriber_uplink.dart';
import '../../../theme/colors.dart';
import '../../../theme/typography.dart';
import 'device_chip_micro.dart' show DeviceProbeBus;

/// خليّة «السكتر / PON» بجدول الحاسبة ([SubscriberUplinks]): أيقونة البرج واسم السكتر (SSID) للاسلكيّ، أو أيقونة الكيبل
/// و«PON 3» وتحتها «ONU 7» للضوئيّ — وما لا يُعرف «—». تتحدّث مع موجة الفحص ومع ربط «شبكة الألياف»، والمرور يُظهر النصّ
/// كاملاً ومصدره. الاسم الطويل يُقصّ بـ«…» داخل الخليّة (يُسحب العمود ليتّسع) ولا يخرج منها.
class SubscriberUplinkCell extends StatelessWidget {
  const SubscriberUplinkCell({super.key, required this.sub});

  final Subscriber sub;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ListenableBuilder(
      listenable: Listenable.merge([DeviceProbeBus.tick, SubscriberUplinks.version]),
      builder: (context, _) {
        final u = SubscriberUplinks.of(sub);
        if (u == null) {
          return Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text('—', style: AppType.muted(color: AppColors.textLow)),
          );
        }
        final online = sub.isOnline;
        final sector = u.kind == UplinkKind.sector;
        final detail = isoJoin(u.details, ' · ');
        return Tooltip(
          message: u.tip,
          waitDuration: const Duration(milliseconds: 400),
          child: Row(
            children: [
              Icon(
                sector ? LucideIcons.radioTower300 : LucideIcons.cable300,
                size: 14,
                color: online ? (sector ? AppColors.info : AppColors.brandAccent) : AppColors.textLow,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      iso(u.title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.label(color: online ? AppColors.textBody : AppColors.textMid)
                          .copyWith(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    if (detail.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
