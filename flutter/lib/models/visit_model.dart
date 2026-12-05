class VisitModel {
  final int id;
  final int? doctor;
  final String? doctorName;
  final int? session;
  final String? date;
  final String? notes;
  final List<dynamic>? productsShown;
  final bool activatedAsked;
  final bool? sampleGiven;
  final String? feedback;
  final String? nextVisitScheduled;
  final String? staffName;

  const VisitModel({
    required this.id,
    this.doctor,
    this.doctorName,
    this.session,
    this.date,
    this.notes,
    this.productsShown,
    required this.activatedAsked,
    this.sampleGiven,
    this.feedback,
    this.nextVisitScheduled,
    this.staffName,
  });

  factory VisitModel.fromJson(Map<String, dynamic> j) => VisitModel(
        id: j['id'] as int,
        doctor: j['doctor'] as int?,
        doctorName: j['doctor_name'] as String?,
        session: j['session'] as int?,
        date: j['date'] as String?,
        notes: j['notes'] as String?,
        productsShown: j['products_shown'] as List?,
        activatedAsked: j['activated_asked'] as bool? ?? false,
        sampleGiven: j['sample_given'] as bool?,
        feedback: j['feedback'] as String?,
        nextVisitScheduled: j['next_visit_scheduled'] as String?,
        staffName: j['staff_name'] as String?,
      );
}
