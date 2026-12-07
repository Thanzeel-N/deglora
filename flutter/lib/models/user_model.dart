class UserModel {
  final int id;
  final String username;
  final String? firstName;
  final String? lastName;
  final String? email;
  final String? phone;
  final String role;
  final bool isSupervisor;
  final bool isExpenseEnabled;
  final bool isApproved;
  final String? address;
  final String? profilePictureUrl;
  final bool supCanViewSalary;
  final bool supCanViewBankAccount;
  final bool supCanViewAttendance;
  final bool supCanViewExpenses;
  final bool supCanEditProfile;
  final bool supCanViewSamples;
  final bool supCanApproveSamples;

  const UserModel({
    required this.id,
    required this.username,
    this.firstName,
    this.lastName,
    this.email,
    this.phone,
    this.role = 'staff',
    this.isSupervisor = false,
    this.isExpenseEnabled = true,
    this.isApproved = false,
    this.address,
    this.profilePictureUrl,
    this.supCanViewSalary = false,
    this.supCanViewBankAccount = false,
    this.supCanViewAttendance = true,
    this.supCanViewExpenses = true,
    this.supCanEditProfile = false,
    this.supCanViewSamples = false,
    this.supCanApproveSamples = true,
  });

  bool get isOwner => role == 'owner';

  String get fullName {
    final f = firstName ?? '';
    final l = lastName ?? '';
    final name = ('$f $l').trim();
    return name.isEmpty ? username : name;
  }

  String get displayName => fullName;

  factory UserModel.fromJson(Map<String, dynamic> json) {
    return UserModel(
      id: json['id'] as int? ?? 0,
      username: json['username'] as String? ?? '',
      firstName: json['first_name'] as String?,
      lastName: json['last_name'] as String?,
      email: json['email'] as String?,
      phone: json['phone'] as String?,
      role: json['role'] as String? ?? 'staff',
      isSupervisor: json['is_supervisor'] as bool? ?? false,
      isExpenseEnabled: json['is_expense_enabled'] as bool? ?? true,
      isApproved: json['is_approved'] as bool? ?? false,
      address: json['address'] as String?,
      profilePictureUrl: json['profile_picture_url'] as String?,
      supCanViewSalary: json['sup_can_view_salary'] as bool? ?? false,
      supCanViewBankAccount: json['sup_can_view_bank_account'] as bool? ?? false,
      supCanViewAttendance: json['sup_can_view_attendance'] as bool? ?? true,
      supCanViewExpenses: json['sup_can_view_expenses'] as bool? ?? true,
      supCanEditProfile: json['sup_can_edit_profile'] as bool? ?? false,
      supCanViewSamples: json['sup_can_view_samples'] as bool? ?? false,
      supCanApproveSamples: json['sup_can_approve_samples'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        'first_name': firstName,
        'last_name': lastName,
        'email': email,
        'phone': phone,
        'role': role,
        'is_supervisor': isSupervisor,
        'is_expense_enabled': isExpenseEnabled,
        'is_approved': isApproved,
        'address': address,
        'profile_picture_url': profilePictureUrl,
        'sup_can_view_salary': supCanViewSalary,
        'sup_can_view_bank_account': supCanViewBankAccount,
        'sup_can_view_attendance': supCanViewAttendance,
        'sup_can_view_expenses': supCanViewExpenses,
        'sup_can_edit_profile': supCanEditProfile,
        'sup_can_view_samples': supCanViewSamples,
        'sup_can_approve_samples': supCanApproveSamples,
      };

  UserModel copyWith({
    int? id,
    String? username,
    String? firstName,
    String? lastName,
    String? email,
    String? phone,
    String? role,
    bool? isSupervisor,
    bool? isExpenseEnabled,
    bool? isApproved,
    String? address,
    String? profilePictureUrl,
    bool? supCanViewSalary,
    bool? supCanViewBankAccount,
    bool? supCanViewAttendance,
    bool? supCanViewExpenses,
    bool? supCanEditProfile,
    bool? supCanViewSamples,
    bool? supCanApproveSamples,
  }) {
    return UserModel(
      id: id ?? this.id,
      username: username ?? this.username,
      firstName: firstName ?? this.firstName,
      lastName: lastName ?? this.lastName,
      email: email ?? this.email,
      phone: phone ?? this.phone,
      role: role ?? this.role,
      isSupervisor: isSupervisor ?? this.isSupervisor,
      isExpenseEnabled: isExpenseEnabled ?? this.isExpenseEnabled,
      isApproved: isApproved ?? this.isApproved,
      address: address ?? this.address,
      profilePictureUrl: profilePictureUrl ?? this.profilePictureUrl,
      supCanViewSalary: supCanViewSalary ?? this.supCanViewSalary,
      supCanViewBankAccount: supCanViewBankAccount ?? this.supCanViewBankAccount,
      supCanViewAttendance: supCanViewAttendance ?? this.supCanViewAttendance,
      supCanViewExpenses: supCanViewExpenses ?? this.supCanViewExpenses,
      supCanEditProfile: supCanEditProfile ?? this.supCanEditProfile,
      supCanViewSamples: supCanViewSamples ?? this.supCanViewSamples,
      supCanApproveSamples: supCanApproveSamples ?? this.supCanApproveSamples,
    );
  }
}
