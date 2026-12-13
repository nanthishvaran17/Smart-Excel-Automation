/// User account and profile for Smart Excel Scan.
enum Role {
  member,
  owner;

  String get displayName => this == Role.owner ? 'Owner' : 'User';

  String get displayNameTamil =>
      this == Role.owner ? 'உரிமையாளர்' : 'பயனர்';
}

class User {
  final String id;
  final String name;
  final String email;
  final Role role;
  final bool biometricEnabled;

  const User({
    required this.id,
    required this.name,
    required this.email,
    this.role = Role.owner,
    this.biometricEnabled = false,
  });

  User copyWith({
    String? id,
    String? name,
    String? email,
    Role? role,
    bool? biometricEnabled,
  }) {
    return User(
      id: id ?? this.id,
      name: name ?? this.name,
      email: email ?? this.email,
      role: role ?? this.role,
      biometricEnabled: biometricEnabled ?? this.biometricEnabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'role': role.name,
        'biometricEnabled': biometricEnabled,
      };

  factory User.fromJson(Map<String, dynamic> json) {
    final rawRole = (json['role'] as String?) ?? 'owner';
    final parsedRole = rawRole == 'owner' ? Role.owner : Role.member;
    return User(
      id: json['id'] as String,
      name: json['name'] as String,
      email: json['email'] as String,
      role: parsedRole,
      biometricEnabled: (json['biometricEnabled'] as bool?) ?? false,
    );
  }
}
