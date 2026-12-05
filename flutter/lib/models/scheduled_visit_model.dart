class ScheduledVisitModel {
  final int id;
  final int? staff;
  final String staffName;
  final int doctor;
  final String doctorName;
  final String? hospitalName;
  final String scheduledDate; // yyyy-MM-dd
  final String? scheduledTime; // HH:mm:ss or null
  final String notes;
  final bool isCompleted;
  final String createdAt;

  const ScheduledVisitModel({
    required this.id,
    this.staff,
    required this.staffName,
    required this.doctor,
    required this.doctorName,
    this.hospitalName,
    required this.scheduledDate,
    this.scheduledTime,
    required this.notes,
    required this.isCompleted,
    required this.createdAt,
  });

  factory ScheduledVisitModel.fromJson(Map<String, dynamic> j) {
    return ScheduledVisitModel(
      id: j['id'] as int,
      staff: j['staff'] as int?,
      staffName: j['staff_name'] as String? ?? '',
      doctor: j['doctor'] as int,
      doctorName: j['doctor_name'] as String? ?? '',
      hospitalName: j['hospital_name'] as String?,
      scheduledDate: j['scheduled_date'] as String,
      scheduledTime: j['scheduled_time'] as String?,
      notes: j['notes'] as String? ?? '',
      isCompleted: j['is_completed'] as bool? ?? false,
      createdAt: j['created_at'] as String? ?? '',
    );
  }
}
