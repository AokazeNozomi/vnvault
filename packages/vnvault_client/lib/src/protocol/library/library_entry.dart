/* AUTOMATICALLY GENERATED CODE DO NOT MODIFY */
/*   To generate run: "serverpod generate"    */

// ignore_for_file: implementation_imports
// ignore_for_file: library_private_types_in_public_api
// ignore_for_file: non_constant_identifier_names
// ignore_for_file: public_member_api_docs
// ignore_for_file: type_literal_in_constant_pattern
// ignore_for_file: use_super_parameters
// ignore_for_file: invalid_use_of_internal_member

// ignore_for_file: no_leading_underscores_for_library_prefixes
import 'package:serverpod_client/serverpod_client.dart' as _isc;

abstract class LibraryEntry
    implements _isc.SerializableModel, _isc.ProtocolSerialization {
  LibraryEntry._({
    this.id,
    required this.folder,
    required this.executable,
    required this.title,
    this.vndbId,
  });

  factory LibraryEntry({
    int? id,
    required String folder,
    required String executable,
    required String title,
    String? vndbId,
  }) = _LibraryEntryImpl;

  factory LibraryEntry.fromJson(Map<String, dynamic> jsonSerialization) {
    return LibraryEntry(
      id: jsonSerialization['id'] as int?,
      folder: jsonSerialization['folder'] as String,
      executable: jsonSerialization['executable'] as String,
      title: jsonSerialization['title'] as String,
      vndbId: jsonSerialization['vndbId'] as String?,
    );
  }

  /// The database id, set if the object has been inserted into the
  /// database or if it has been fetched from the database. Otherwise,
  /// the id will be null.
  int? id;

  String folder;

  String executable;

  String title;

  String? vndbId;

  /// Returns a shallow copy of this [LibraryEntry]
  /// with some or all fields replaced by the given arguments.
  @_isc.useResult
  LibraryEntry copyWith({
    int? id,
    String? folder,
    String? executable,
    String? title,
    String? vndbId,
  });
  @override
  Map<String, dynamic> toJson() {
    return {
      '__className__': 'LibraryEntry',
      if (id != null) 'id': id,
      'folder': folder,
      'executable': executable,
      'title': title,
      if (vndbId != null) 'vndbId': vndbId,
    };
  }

  @override
  Map<String, dynamic> toJsonForProtocol() {
    return {
      '__className__': 'LibraryEntry',
      if (id != null) 'id': id,
      'folder': folder,
      'executable': executable,
      'title': title,
      if (vndbId != null) 'vndbId': vndbId,
    };
  }

  @override
  String toString() {
    return _isc.SerializationManager.encode(this);
  }
}

class _Undefined {}

class _LibraryEntryImpl extends LibraryEntry {
  _LibraryEntryImpl({
    int? id,
    required String folder,
    required String executable,
    required String title,
    String? vndbId,
  }) : super._(
         id: id,
         folder: folder,
         executable: executable,
         title: title,
         vndbId: vndbId,
       );

  /// Returns a shallow copy of this [LibraryEntry]
  /// with some or all fields replaced by the given arguments.
  @_isc.useResult
  @override
  LibraryEntry copyWith({
    Object? id = _Undefined,
    String? folder,
    String? executable,
    String? title,
    Object? vndbId = _Undefined,
  }) {
    return LibraryEntry(
      id: id is int? ? id : this.id,
      folder: folder ?? this.folder,
      executable: executable ?? this.executable,
      title: title ?? this.title,
      vndbId: vndbId is String? ? vndbId : this.vndbId,
    );
  }
}
