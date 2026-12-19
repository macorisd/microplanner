import 'workspace_delta.dart';
import 'workspace_intent.dart';

/// A persisted intent and, once sent, its exact retryable request body.
/// Tokens never enter this record; each attempt uses the current same-owner session.
class WorkspaceOperation {
  final String id;
  WorkspaceDelta delta;
  final DateTime createdAt;
  final String? sourceId;
  final Map<String, dynamic>? importData;
  Map<String, dynamic>? request;
  bool uncertain;
  String? failure;
  int conflicts;
  Set<String> dependencies;
  List<WorkspaceDeltaItem> context;
  List<WorkspaceOrder> ordering;
  String? failureCode;
  String? blockedBy;
  final Map<String, String>? importIds;
  final bool semanticOrdering;
  DateTime? retryAt;
  String? constraintBlockedBy;
  final bool settled;
  int sequence;

  WorkspaceOperation({
    required this.id,
    required this.delta,
    required this.createdAt,
    this.sourceId,
    this.importData,
    this.request,
    this.uncertain = false,
    this.failure,
    this.conflicts = 0,
    Set<String>? dependencies,
    this.context = const [],
    this.ordering = const [],
    this.failureCode,
    this.blockedBy,
    this.importIds,
    this.semanticOrdering = true,
    this.retryAt,
    this.constraintBlockedBy,
    this.settled = false,
    this.sequence = 0,
  }) : dependencies = dependencies ?? {};

  factory WorkspaceOperation.fromJson(
    Map<String, dynamic> json,
  ) => WorkspaceOperation(
    id: json['id'] as String,
    delta: WorkspaceDelta.fromJson(
      Map<String, dynamic>.from(json['delta'] as Map),
    ),
    createdAt: DateTime.parse(json['createdAt'] as String),
    sourceId: json['sourceId'] as String?,
    importData: json['importData'] == null
        ? null
        : Map<String, dynamic>.from(json['importData'] as Map),
    request: json['request'] == null
        ? null
        : Map<String, dynamic>.from(json['request'] as Map),
    uncertain: json['uncertain'] as bool? ?? false,
    failure: json['failure'] as String?,
    conflicts: json['conflicts'] as int? ?? 0,
    dependencies: Set<String>.from(json['dependencies'] as List? ?? const []),
    context: WorkspaceDelta.fromJson({'items': json['context'] ?? []}).items,
    ordering: [
      for (final row in json['ordering'] as List? ?? const [])
        WorkspaceOrder.fromJson(Map<String, dynamic>.from(row as Map)),
    ],
    failureCode: json['failureCode'] as String?,
    blockedBy: json['blockedBy'] as String?,
    semanticOrdering: json['semanticOrdering'] as bool? ?? false,
    retryAt: DateTime.tryParse(json['retryAt'] as String? ?? ''),
    constraintBlockedBy: json['constraintBlockedBy'] as String?,
    settled: json['settled'] as bool? ?? false,
    sequence: json['sequence'] as int? ?? 0,
    importIds: json['importIds'] == null
        ? null
        : Map<String, String>.from(json['importIds'] as Map),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'delta': delta.toJson(),
    'createdAt': createdAt.toUtc().toIso8601String(),
    'sourceId': sourceId,
    'importData': importData,
    'request': request,
    'uncertain': uncertain,
    'failure': failure,
    'conflicts': conflicts,
    'dependencies': dependencies.toList(),
    'context': context.map((item) => item.toJson()).toList(),
    'ordering': ordering.map((item) => item.toJson()).toList(),
    'failureCode': failureCode,
    'blockedBy': blockedBy,
    'semanticOrdering': semanticOrdering,
    if (retryAt != null) 'retryAt': retryAt!.toUtc().toIso8601String(),
    if (constraintBlockedBy != null) 'constraintBlockedBy': constraintBlockedBy,
    if (settled) 'settled': true,
    'sequence': sequence,
    if (importIds != null) 'importIds': importIds,
  };
}
