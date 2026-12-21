import 'weekly_display.dart';

sealed class WeeklyDrag {
  const WeeklyDrag();
  String? get placementId =>
      this is PlannedDrag ? (this as PlannedDrag)._id : null;
}

final class PlannedDrag extends WeeklyDrag {
  const PlannedDrag(this._id);
  final String _id;
}

final class DeadlineDrag extends WeeklyDrag {
  const DeadlineDrag(this.taskId);
  final String taskId;
}

final class DayDrag extends WeeklyDrag {
  const DayDrag(this.date, this.face);
  final String date;
  final WeeklyDisplay face;
}
