// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'preferences.dart';

class ThemePreferenceMapper extends EnumMapper<ThemePreference> {
  ThemePreferenceMapper._();

  static ThemePreferenceMapper? _instance;
  static ThemePreferenceMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = ThemePreferenceMapper._());
    }
    return _instance!;
  }

  static ThemePreference fromValue(dynamic value) {
    ensureInitialized();
    return MapperContainer.globals.fromValue(value);
  }

  @override
  ThemePreference decode(dynamic value) {
    switch (value) {
      case r'dark':
        return ThemePreference.dark;
      case r'light':
        return ThemePreference.light;
      case r'system':
        return ThemePreference.system;
      default:
        throw MapperException.unknownEnumValue(value);
    }
  }

  @override
  dynamic encode(ThemePreference self) {
    switch (self) {
      case ThemePreference.dark:
        return r'dark';
      case ThemePreference.light:
        return r'light';
      case ThemePreference.system:
        return r'system';
    }
  }
}

extension ThemePreferenceMapperExtension on ThemePreference {
  String toValue() {
    ThemePreferenceMapper.ensureInitialized();
    return MapperContainer.globals.toValue<ThemePreference>(this) as String;
  }
}

class PreferencesMapper extends ClassMapperBase<Preferences> {
  PreferencesMapper._();

  static PreferencesMapper? _instance;
  static PreferencesMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = PreferencesMapper._());
      ThemePreferenceMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'Preferences';

  static bool _$grid(Preferences v) => v.grid;
  static const Field<Preferences, bool> _f$grid = Field(
    'grid',
    _$grid,
    opt: true,
    def: true,
  );
  static bool _$solid(Preferences v) => v.solid;
  static const Field<Preferences, bool> _f$solid = Field(
    'solid',
    _$solid,
    opt: true,
    def: false,
  );
  static bool _$webRtc(Preferences v) => v.webRtc;
  static const Field<Preferences, bool> _f$webRtc = Field(
    'webRtc',
    _$webRtc,
    opt: true,
    def: false,
  );
  static bool _$highFrameRate(Preferences v) => v.highFrameRate;
  static const Field<Preferences, bool> _f$highFrameRate = Field(
    'highFrameRate',
    _$highFrameRate,
    opt: true,
    def: false,
  );
  static bool _$software(Preferences v) => v.software;
  static const Field<Preferences, bool> _f$software = Field(
    'software',
    _$software,
    opt: true,
    def: false,
  );
  static int _$spoiler(Preferences v) => v.spoiler;
  static const Field<Preferences, int> _f$spoiler = Field(
    'spoiler',
    _$spoiler,
    opt: true,
    def: 0,
  );
  static int _$sexual(Preferences v) => v.sexual;
  static const Field<Preferences, int> _f$sexual = Field(
    'sexual',
    _$sexual,
    opt: true,
    def: 0,
  );
  static int _$violence(Preferences v) => v.violence;
  static const Field<Preferences, int> _f$violence = Field(
    'violence',
    _$violence,
    opt: true,
    def: 0,
  );
  static bool _$content(Preferences v) => v.content;
  static const Field<Preferences, bool> _f$content = Field(
    'content',
    _$content,
    opt: true,
    def: true,
  );
  static bool _$technical(Preferences v) => v.technical;
  static const Field<Preferences, bool> _f$technical = Field(
    'technical',
    _$technical,
    opt: true,
    def: true,
  );
  static bool _$sensitive(Preferences v) => v.sensitive;
  static const Field<Preferences, bool> _f$sensitive = Field(
    'sensitive',
    _$sensitive,
    opt: true,
    def: false,
  );
  static bool _$wine(Preferences v) => v.wine;
  static const Field<Preferences, bool> _f$wine = Field(
    'wine',
    _$wine,
    opt: true,
    def: false,
  );
  static bool _$japanese(Preferences v) => v.japanese;
  static const Field<Preferences, bool> _f$japanese = Field(
    'japanese',
    _$japanese,
    opt: true,
    def: true,
  );
  static bool _$dxvk(Preferences v) => v.dxvk;
  static const Field<Preferences, bool> _f$dxvk = Field(
    'dxvk',
    _$dxvk,
    opt: true,
    def: true,
  );
  static bool _$gamescope(Preferences v) => v.gamescope;
  static const Field<Preferences, bool> _f$gamescope = Field(
    'gamescope',
    _$gamescope,
    opt: true,
    def: false,
  );
  static String _$protonPath(Preferences v) => v.protonPath;
  static const Field<Preferences, String> _f$protonPath = Field(
    'protonPath',
    _$protonPath,
    opt: true,
    def: '',
  );
  static bool _$sync(Preferences v) => v.sync;
  static const Field<Preferences, bool> _f$sync = Field(
    'sync',
    _$sync,
    opt: true,
    def: true,
  );
  static ThemePreference _$theme(Preferences v) => v.theme;
  static const Field<Preferences, ThemePreference> _f$theme = Field(
    'theme',
    _$theme,
    opt: true,
    def: ThemePreference.dark,
  );

  @override
  final MappableFields<Preferences> fields = const {
    #grid: _f$grid,
    #solid: _f$solid,
    #webRtc: _f$webRtc,
    #highFrameRate: _f$highFrameRate,
    #software: _f$software,
    #spoiler: _f$spoiler,
    #sexual: _f$sexual,
    #violence: _f$violence,
    #content: _f$content,
    #technical: _f$technical,
    #sensitive: _f$sensitive,
    #wine: _f$wine,
    #japanese: _f$japanese,
    #dxvk: _f$dxvk,
    #gamescope: _f$gamescope,
    #protonPath: _f$protonPath,
    #sync: _f$sync,
    #theme: _f$theme,
  };

  static Preferences _instantiate(DecodingData data) {
    return Preferences(
      grid: data.dec(_f$grid),
      solid: data.dec(_f$solid),
      webRtc: data.dec(_f$webRtc),
      highFrameRate: data.dec(_f$highFrameRate),
      software: data.dec(_f$software),
      spoiler: data.dec(_f$spoiler),
      sexual: data.dec(_f$sexual),
      violence: data.dec(_f$violence),
      content: data.dec(_f$content),
      technical: data.dec(_f$technical),
      sensitive: data.dec(_f$sensitive),
      wine: data.dec(_f$wine),
      japanese: data.dec(_f$japanese),
      dxvk: data.dec(_f$dxvk),
      gamescope: data.dec(_f$gamescope),
      protonPath: data.dec(_f$protonPath),
      sync: data.dec(_f$sync),
      theme: data.dec(_f$theme),
    );
  }

  @override
  final Function instantiate = _instantiate;

  static Preferences fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<Preferences>(map);
  }

  static Preferences fromJson(String json) {
    return ensureInitialized().decodeJson<Preferences>(json);
  }
}

mixin PreferencesMappable {
  String toJson() {
    return PreferencesMapper.ensureInitialized().encodeJson<Preferences>(
      this as Preferences,
    );
  }

  Map<String, dynamic> toMap() {
    return PreferencesMapper.ensureInitialized().encodeMap<Preferences>(
      this as Preferences,
    );
  }

  PreferencesCopyWith<Preferences, Preferences, Preferences> get copyWith =>
      _PreferencesCopyWithImpl<Preferences, Preferences>(
        this as Preferences,
        $identity,
        $identity,
      );
  @override
  String toString() {
    return PreferencesMapper.ensureInitialized().stringifyValue(
      this as Preferences,
    );
  }

  @override
  bool operator ==(Object other) {
    return PreferencesMapper.ensureInitialized().equalsValue(
      this as Preferences,
      other,
    );
  }

  @override
  int get hashCode {
    return PreferencesMapper.ensureInitialized().hashValue(this as Preferences);
  }
}

extension PreferencesValueCopy<$R, $Out>
    on ObjectCopyWith<$R, Preferences, $Out> {
  PreferencesCopyWith<$R, Preferences, $Out> get $asPreferences =>
      $base.as((v, t, t2) => _PreferencesCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class PreferencesCopyWith<$R, $In extends Preferences, $Out>
    implements ClassCopyWith<$R, $In, $Out> {
  $R call({
    bool? grid,
    bool? solid,
    bool? webRtc,
    bool? highFrameRate,
    bool? software,
    int? spoiler,
    int? sexual,
    int? violence,
    bool? content,
    bool? technical,
    bool? sensitive,
    bool? wine,
    bool? japanese,
    bool? dxvk,
    bool? gamescope,
    String? protonPath,
    bool? sync,
    ThemePreference? theme,
  });
  PreferencesCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t);
}

class _PreferencesCopyWithImpl<$R, $Out>
    extends ClassCopyWithBase<$R, Preferences, $Out>
    implements PreferencesCopyWith<$R, Preferences, $Out> {
  _PreferencesCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<Preferences> $mapper =
      PreferencesMapper.ensureInitialized();
  @override
  $R call({
    bool? grid,
    bool? solid,
    bool? webRtc,
    bool? highFrameRate,
    bool? software,
    int? spoiler,
    int? sexual,
    int? violence,
    bool? content,
    bool? technical,
    bool? sensitive,
    bool? wine,
    bool? japanese,
    bool? dxvk,
    bool? gamescope,
    String? protonPath,
    bool? sync,
    ThemePreference? theme,
  }) => $apply(
    FieldCopyWithData({
      if (grid != null) #grid: grid,
      if (solid != null) #solid: solid,
      if (webRtc != null) #webRtc: webRtc,
      if (highFrameRate != null) #highFrameRate: highFrameRate,
      if (software != null) #software: software,
      if (spoiler != null) #spoiler: spoiler,
      if (sexual != null) #sexual: sexual,
      if (violence != null) #violence: violence,
      if (content != null) #content: content,
      if (technical != null) #technical: technical,
      if (sensitive != null) #sensitive: sensitive,
      if (wine != null) #wine: wine,
      if (japanese != null) #japanese: japanese,
      if (dxvk != null) #dxvk: dxvk,
      if (gamescope != null) #gamescope: gamescope,
      if (protonPath != null) #protonPath: protonPath,
      if (sync != null) #sync: sync,
      if (theme != null) #theme: theme,
    }),
  );
  @override
  Preferences $make(CopyWithData data) => Preferences(
    grid: data.get(#grid, or: $value.grid),
    solid: data.get(#solid, or: $value.solid),
    webRtc: data.get(#webRtc, or: $value.webRtc),
    highFrameRate: data.get(#highFrameRate, or: $value.highFrameRate),
    software: data.get(#software, or: $value.software),
    spoiler: data.get(#spoiler, or: $value.spoiler),
    sexual: data.get(#sexual, or: $value.sexual),
    violence: data.get(#violence, or: $value.violence),
    content: data.get(#content, or: $value.content),
    technical: data.get(#technical, or: $value.technical),
    sensitive: data.get(#sensitive, or: $value.sensitive),
    wine: data.get(#wine, or: $value.wine),
    japanese: data.get(#japanese, or: $value.japanese),
    dxvk: data.get(#dxvk, or: $value.dxvk),
    gamescope: data.get(#gamescope, or: $value.gamescope),
    protonPath: data.get(#protonPath, or: $value.protonPath),
    sync: data.get(#sync, or: $value.sync),
    theme: data.get(#theme, or: $value.theme),
  );

  @override
  PreferencesCopyWith<$R2, Preferences, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  ) => _PreferencesCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

