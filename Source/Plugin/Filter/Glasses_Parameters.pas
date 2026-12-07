unit Glasses_Parameters;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// 設定メタデータをホストに登録し、専用画面の確定値を標準設定へ反映する。

interface

uses AviUtl2FilterTypes, Glasses_Settings;

type
  TGlassesEditValues = record
    Settings: TGlassesSettings;                  // 専用画面が編集する開始時の控え。
    ReadOnly: TGlassesTrackSet;                   // 移動設定など、専用画面から保存しない項目。
    TrackText: array[TGlassesTrack] of UTF8String; // 差分の照合と失敗時の復元に使うホスト表記。
    ColorText: array[TGlassesMaterial] of UTF8String;
    KindText, PadText, DepthOriginText, TempleDepthText: UTF8String;
  end;

// DLLが所有する項目および設定ボタンを、ホストに公開する表へ登録する。
procedure RegisterGlassesParameters(EditCallback: TFilterItemButtonCallback2);
// 編集コールバック中にホストの値を読み、文字列は編集画面が使える控えにする。
function ReadGlassesEditValues(Edit: PEDIT_SECTION; Obj: OBJECT_HANDLE;
  Effect: PWideChar): TGlassesEditValues;
// 編集で変わった項目を保存し、一部が失敗したときは適用済みの値を元に戻す。
procedure WriteGlassesEditValues(Edit: PEDIT_SECTION; Obj: OBJECT_HANDLE;
  Effect: PWideChar; const Original: TGlassesEditValues; const Changed: TGlassesSettings);
// フレームの描画値をホスト管理の項目から読み取る。
function ReadGlassesFrame: TGlassesSettings;

implementation

uses System.SysUtils, System.Math, Winapi.Windows,
  PluginFilterTable, ColorPickerColorCode, Vcl.Graphics;

type
  TItemText = record
    Name: PWideChar;
    Before, After: UTF8String;
  end;

var
  GroupItems, GroupEnds: array[TGlassesGroup] of TFILTER_ITEM_GROUP;
  TrackItems: array[TGlassesTrack] of TFILTER_ITEM_TRACK;
  ColorItems: array[TGlassesMaterial] of TFILTER_ITEM_COLOR;
  KindItem, PadItem, DepthOriginItem, TempleDepthItem: TFILTER_ITEM_SELECT;
  KindChoices: array[0..Ord(High(TGlassesKind))+1] of TFILTER_ITEM_SELECT_ITEM;
  DepthOriginChoices: array[0..Ord(High(TGlassesDepthOrigin))+1] of TFILTER_ITEM_SELECT_ITEM;
  TempleDepthChoices: array[0..Ord(High(TTempleDepthMode))+1] of TFILTER_ITEM_SELECT_ITEM;
  PadChoices: array[0..Ord(High(TPadStyle))+1] of TFILTER_ITEM_SELECT_ITEM;
  SettingsButton: TFILTER_ITEM_BUTTON;

function ReadGlassesFrame: TGlassesSettings;
var
  Track: TGlassesTrack;
  Material: TGlassesMaterial;
begin
  Result := DefaultGlassesSettings;
  for Track := Low(TGlassesTrack) to High(TGlassesTrack) do
    Result.Values[Track] := LimitTrack(Track,TrackItems[Track].Value);
  for Material := Low(TGlassesMaterial) to High(TGlassesMaterial) do
    with ColorItems[Material] do Result.Colors[Material] := Cardinal(R) shl 16 or Cardinal(G) shl 8 or B;
  if InRange(KindItem.Value,Ord(Low(TGlassesKind)),Ord(High(TGlassesKind))) then
    Result.Kind := TGlassesKind(KindItem.Value);
  if InRange(DepthOriginItem.Value,Ord(Low(TGlassesDepthOrigin)),Ord(High(TGlassesDepthOrigin))) then
    Result.DepthOrigin := TGlassesDepthOrigin(DepthOriginItem.Value);
  if InRange(TempleDepthItem.Value,Ord(Low(TTempleDepthMode)),Ord(High(TTempleDepthMode))) then
    Result.TempleDepth := TTempleDepthMode(TempleDepthItem.Value);
  if InRange(PadItem.Value,Ord(Low(TPadStyle)),Ord(High(TPadStyle))) then
    Result.Pads := TPadStyle(PadItem.Value);
end;

function DecodeColor(const Text: UTF8String; DefaultColor: Cardinal): Cardinal;
var
  RGBHex: string;
  Value: TColor;
begin
  RGBHex := Trim(UTF8ToString(Text));
  if RGBHex.StartsWith('$') then Delete(RGBHex,1,1);
  if RGBHex.StartsWith('0x',True) then Delete(RGBHex,1,2);
  Result := DefaultColor;
  if TryParseColorCode(RGBHex,Value) then
    Result := Cardinal(GetRValue(Value)) shl 16 or Cardinal(GetGValue(Value)) shl 8 or GetBValue(Value);
end;

function ReadItem(Edit: PEDIT_SECTION; Obj: OBJECT_HANDLE; Effect, Name: PWideChar;
  DefaultText: PWideChar = nil): UTF8String;
var
  Value: PAnsiChar;
begin
  Value := Edit^.GetObjectItemValue(Obj,Effect,Name);
  if Value = nil then
  begin
    if DefaultText <> nil then Exit(UTF8String(DefaultText));
    raise EInvalidOp.CreateFmt('設定「%s」を読み込めませんでした。',[string(Name)]);
  end;
  // 次の編集API呼び出しの前にホスト所有の文字列をコピーする。
  Result := UTF8String(Value);
end;

function ReadGlassesEditValues(Edit: PEDIT_SECTION; Obj: OBJECT_HANDLE;
  Effect: PWideChar): TGlassesEditValues;
var
  Track: TGlassesTrack;
  Material: TGlassesMaterial;
  Kind: TGlassesKind;
  DepthOrigin: TGlassesDepthOrigin;
  TempleDepth: TTempleDepthMode;
  Pads: TPadStyle;
  NumberText: string;
  Comma: Integer;
  Parsed: Double;
begin
  Result := Default(TGlassesEditValues);
  Result.Settings := DefaultGlassesSettings;
  Result.KindText := ReadItem(Edit,Obj,Effect,KindName);
  for Kind := Low(TGlassesKind) to High(TGlassesKind) do
    if Result.KindText = UTF8String(KindNames[Kind]) then Result.Settings.Kind := Kind;
  Result.DepthOriginText := ReadItem(Edit,Obj,Effect,DepthOriginName,DepthOriginNames[gdoHinge]);
  for DepthOrigin := Low(TGlassesDepthOrigin) to High(TGlassesDepthOrigin) do
    if Result.DepthOriginText = UTF8String(DepthOriginNames[DepthOrigin]) then
      Result.Settings.DepthOrigin := DepthOrigin;
  Result.TempleDepthText := ReadItem(Edit,Obj,Effect,TempleDepthName,TempleDepthNames[tdmNormal]);
  for TempleDepth := Low(TTempleDepthMode) to High(TTempleDepthMode) do
    if Result.TempleDepthText = UTF8String(TempleDepthNames[TempleDepth]) then
      Result.Settings.TempleDepth := TempleDepth;
  Result.PadText := ReadItem(Edit,Obj,Effect,PadName);
  for Pads := Low(TPadStyle) to High(TPadStyle) do
    if Result.PadText = UTF8String(PadNames[Pads]) then Result.Settings.Pads := Pads;
  for Track := Low(TGlassesTrack) to High(TGlassesTrack) do
  begin
    Result.TrackText[Track] := ReadItem(Edit,Obj,Effect,Tracks[Track].Name);
    NumberText := UTF8ToString(Result.TrackText[Track]);
    Comma := Pos(',',NumberText);
    if Comma > 0 then
    begin
      Include(Result.ReadOnly,Track);
      NumberText := Copy(NumberText,1,Comma-1);
    end;
    if TryStrToFloat(NumberText,Parsed,TFormatSettings.Invariant) then
      Result.Settings.Values[Track] := LimitTrack(Track,Parsed)
    else
      Include(Result.ReadOnly,Track);
  end;
  for Material := Low(TGlassesMaterial) to High(TGlassesMaterial) do
  begin
    Result.ColorText[Material] := ReadItem(Edit,Obj,Effect,Materials[Material].Name);
    Result.Settings.Colors[Material] := DecodeColor(Result.ColorText[Material],Materials[Material].Color);
  end;
end;

procedure WriteGlassesEditValues(Edit: PEDIT_SECTION; Obj: OBJECT_HANDLE;
  Effect: PWideChar; const Original: TGlassesEditValues; const Changed: TGlassesSettings);
var
  Changes: array[0..Ord(High(TGlassesTrack))+Ord(High(TGlassesMaterial))+5] of TItemText;
  Track: TGlassesTrack;
  Material: TGlassesMaterial;
  I, Applied, Count: Integer;
  RollbackOK: Boolean;
  Current: PAnsiChar;

  procedure AddChange(Name: PWideChar; const Before, After: UTF8String);
  begin
    Changes[Count].Name := Name;
    Changes[Count].Before := Before;
    Changes[Count].After := After;
    Inc(Count);
  end;

  function WriteItem(Name: PWideChar; const Value: UTF8String): Boolean;
  begin
    Result := Edit^.SetObjectItemValue(Obj,Effect,Name,PAnsiChar(Value));
  end;

begin
  Count := 0;
  if Original.Settings.Kind <> Changed.Kind then
    AddChange(KindName,Original.KindText,UTF8String(KindNames[Changed.Kind]));
  if Original.Settings.DepthOrigin <> Changed.DepthOrigin then
    AddChange(DepthOriginName,Original.DepthOriginText,UTF8String(DepthOriginNames[Changed.DepthOrigin]));
  if Original.Settings.TempleDepth <> Changed.TempleDepth then
    AddChange(TempleDepthName,Original.TempleDepthText,UTF8String(TempleDepthNames[Changed.TempleDepth]));
  if Original.Settings.Pads <> Changed.Pads then
    AddChange(PadName,Original.PadText,UTF8String(PadNames[Changed.Pads]));
  for Track := Low(TGlassesTrack) to High(TGlassesTrack) do
    if not (Track in Original.ReadOnly) and
      (Abs(Original.Settings.Values[Track]-Changed.Values[Track]) > 1E-6) then
      AddChange(Tracks[Track].Name,Original.TrackText[Track],
        UTF8String(FloatToStr(Changed.Values[Track],TFormatSettings.Invariant)));
  for Material := Low(TGlassesMaterial) to High(TGlassesMaterial) do
    if Original.Settings.Colors[Material] <> Changed.Colors[Material] then
      AddChange(Materials[Material].Name,Original.ColorText[Material],
        UTF8String(LowerCase(IntToHex(Changed.Colors[Material],6))));

  // 画面を開いている間に他の編集操作で書き換えられた値を保護する。
  for I := 0 to Count-1 do
  begin
    Current := Edit^.GetObjectItemValue(Obj,Effect,Changes[I].Name);
    if (Current <> nil) and (UTF8String(Current) <> Changes[I].Before) then
      raise EInvalidOp.CreateFmt('設定「%s」は編集中に変更されたため反映できませんでした。',
        [string(Changes[I].Name)]);
  end;
  Applied := 0;
  while Applied < Count do
  begin
    if not WriteItem(Changes[Applied].Name,Changes[Applied].After) then Break;
    Inc(Applied);
  end;
  if Applied = Count then Exit;
  // 途中で失敗したら、適用の逆順でホストの値を元に戻す。
  RollbackOK := True;
  for I := Applied-1 downto 0 do
    if not WriteItem(Changes[I].Name,Changes[I].Before) then RollbackOK := False;
  if RollbackOK then
    raise EInvalidOp.CreateFmt('設定「%s」を反映できませんでした。',[string(Changes[Applied].Name)]);
  raise EInvalidOp.Create('設定の反映と取り消しに失敗しました。AviUtl2 の設定値を確認してください。');
end;

procedure RegisterGlassesParameters(EditCallback: TFilterItemButtonCallback2);
var
  Track: TGlassesTrack;
  Group: TGlassesGroup;
  Material: TGlassesMaterial;
  Kind: TGlassesKind;
  DepthOrigin: TGlassesDepthOrigin;
  TempleDepth: TTempleDepthMode;
  Pads: TPadStyle;
  Color: Cardinal;
begin
  for Kind := Low(TGlassesKind) to High(TGlassesKind) do
  begin
    KindChoices[Ord(Kind)].Name := KindNames[Kind];
    KindChoices[Ord(Kind)].Value := Ord(Kind);
  end;
  for DepthOrigin := Low(TGlassesDepthOrigin) to High(TGlassesDepthOrigin) do
  begin
    DepthOriginChoices[Ord(DepthOrigin)].Name := DepthOriginNames[DepthOrigin];
    DepthOriginChoices[Ord(DepthOrigin)].Value := Ord(DepthOrigin);
  end;
  for TempleDepth := Low(TTempleDepthMode) to High(TTempleDepthMode) do
  begin
    TempleDepthChoices[Ord(TempleDepth)].Name := TempleDepthNames[TempleDepth];
    TempleDepthChoices[Ord(TempleDepth)].Value := Ord(TempleDepth);
  end;
  for Pads := Low(TPadStyle) to High(TPadStyle) do
  begin
    PadChoices[Ord(Pads)].Name := PadNames[Pads];
    PadChoices[Ord(Pads)].Value := Ord(Pads);
  end;
  AddButton(SettingsButton,'眼鏡の設定…',EditCallback);
  AddSelect(TempleDepthItem,TempleDepthName,Ord(tdmNormal),@TempleDepthChoices[0]);
  for Group := Low(TGlassesGroup) to High(TGlassesGroup) do
  begin
    AddGroup(GroupItems[Group],GroupNames[Group],Ord(Group = ggKind));
    if Group = ggKind then
    begin
      AddSelect(KindItem,KindName,Ord(gkFullRim),@KindChoices[0]);
      AddSelect(DepthOriginItem,DepthOriginName,Ord(gdoHinge),@DepthOriginChoices[0]);
    end;
    if Group = ggPad then AddSelect(PadItem,PadName,Ord(psIndependent),@PadChoices[0]);
    for Track := Low(TGlassesTrack) to High(TGlassesTrack) do
      if Tracks[Track].Group = Group then
        with Tracks[Track] do AddTrack(TrackItems[Track],Name,Initial,Minimum,Maximum,Step);
    if Group = ggColor then
      for Material := Low(TGlassesMaterial) to High(TGlassesMaterial) do
      begin
        Color := Materials[Material].Color;
        AddColor(ColorItems[Material],Materials[Material].Name,
          Byte(Color and 255),Byte((Color shr 8) and 255),Byte(Color shr 16),0);
      end;
    AddGroup(GroupEnds[Group],'',0);
  end;
end;

end.
