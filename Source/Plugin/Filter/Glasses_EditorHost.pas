unit Glasses_EditorHost;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// AUF2の描画コールバックで取得した背景を、設定ボタンが受け取る。

interface

uses
  System.Classes, System.SyncObjs, Vcl.ExtCtrls,
  AviUtl2FilterTypes, Glasses_ReferenceFrame, Glasses_Dialog,
  SYNC_MusicStudio_FramebufferCapture;

type
  TGlassesEditorHost = class
  private type
    TCaptureKey = record
      SceneID, Frame: Integer;
      ObjectID, EffectID: Int64;
      function Matches(const Other: TCaptureKey): Boolean;
    end;
  private
    FFrameCapture: TMusicStudioFramebufferCapture;
    FLock: TCriticalSection;
    FReading, FRequested, FShowing: Boolean;
    FRequestedKey, FStoredKey: TCaptureKey;
    FFrame: TGlassesReferenceFrame;
    FNextSampleTick, FWaitUntil: UInt64;
    FDialog: TGlassesDialog;
    function TryReadFrame(const Key: TCaptureKey; out Frame: TGlassesReferenceFrame): Boolean;
    procedure ReceiveBackground(Sender: TObject);
  public
    constructor Create;
    destructor Destroy; override;
    procedure ForgetEffect(EffectID: Int64);
    // 編集ボタンのコールバック内で画面を開き、閉じたら同じ編集セクションに反映する。
    procedure EditGlasses(Edit: PEDIT_SECTION; Obj: OBJECT_HANDLE; Effect: PWideChar);
    // 通常の描画は選択中のプレビューを間引いて採取し、要求時は同じフレームを優先する。
    procedure CaptureDrawnFrame(Video: PFILTER_PROC_VIDEO);
  end;

implementation

uses
  Winapi.Windows, System.SysUtils,
  Glasses_Parameters, Glasses_Settings;

const
  SampleIntervalMS = 250;
  CaptureTimeoutMS = 1200;

function TGlassesEditorHost.TCaptureKey.Matches(const Other: TCaptureKey): Boolean;
begin
  Result := (SceneID = Other.SceneID) and (Frame = Other.Frame) and
    (ObjectID = Other.ObjectID) and (EffectID = Other.EffectID);
end;

constructor TGlassesEditorHost.Create;
begin
  inherited;
  FFrameCapture := TMusicStudioFramebufferCapture.Create;
  FLock := TCriticalSection.Create;
end;

destructor TGlassesEditorHost.Destroy;
begin
  FLock.Free;
  FFrameCapture.Free;
  inherited;
end;

procedure TGlassesEditorHost.ForgetEffect(EffectID: Int64);
begin
  FLock.Acquire;
  try
    if FStoredKey.EffectID = EffectID then FFrame := Default(TGlassesReferenceFrame);
  finally
    FLock.Release;
  end;
end;

function TGlassesEditorHost.TryReadFrame(const Key: TCaptureKey;
  out Frame: TGlassesReferenceFrame): Boolean;
begin
  Frame := Default(TGlassesReferenceFrame);
  FLock.Acquire;
  try
    Result := (Length(FFrame.Pixels) > 0) and FStoredKey.Matches(Key);
    if Result then Frame := FFrame;
  finally
    FLock.Release;
  end;
end;

function IsCurrentEditorFrame(Video: PFILTER_PROC_VIDEO): Boolean;
var
  Edit: PEDIT_SECTION;
  Focus: OBJECT_HANDLE;
begin
  Edit := Video^.Edit;
  if Edit = nil then Exit(False);
  if (Edit^.Info <> nil) and ((Edit^.Info^.SceneID <> Video^.Scene^.ID) or
    (Edit^.Info^.Frame <> Video^.Object_^.OriginFrame)) then Exit(False);
  if Assigned(Edit^.GetFocusObject) and (Video^.Object_^.Handle <> nil) then
  begin
    Focus := Edit^.GetFocusObject();
    if Focus <> nil then Exit(Focus = Video^.Object_^.Handle);
  end;
  Result := (Edit^.Info <> nil) and (Edit^.Info^.Layer = Video^.Object_^.EffectLayer);
end;

procedure TGlassesEditorHost.CaptureDrawnFrame(Video: PFILTER_PROC_VIDEO);
var
  Key: TCaptureKey;
  Frame: TGlassesReferenceFrame;
  Status: string;
  CurrentEditorFrame, Requested, Captured: Boolean;
  NowTick: UInt64;
begin
  if not Assigned(Video^.GetFramebufferTexture2D) or (Video^.Scene = nil) or
    (Video^.Scene^.OriginID <> Video^.Scene^.ID) or
    ((Video^.Scene^.Flag and SCENE_FLAG_REFERENCE_FRAME) <> 0) then Exit;

  Key.SceneID := Video^.Scene^.ID;
  Key.Frame := Video^.Object_^.OriginFrame;
  Key.ObjectID := Video^.Object_^.ID;
  Key.EffectID := Video^.Object_^.EffectID;
  if (Key.ObjectID = 0) or (Key.EffectID = 0) then Exit;
  CurrentEditorFrame := IsCurrentEditorFrame(Video);
  NowTick := GetTickCount64;

  FLock.Acquire;
  try
    Requested := FRequested and FRequestedKey.Matches(Key);
    if FReading or (FRequested and not Requested) then Exit;
    if not Requested and (not CurrentEditorFrame or (NowTick < FNextSampleTick) or
      ((Length(FFrame.Pixels) > 0) and FStoredKey.Matches(Key))) then Exit;
    FReading := True;
    if Requested then FRequested := False;
    FNextSampleTick := NowTick+SampleIntervalMS;
  finally
    FLock.Release;
  end;

  Frame := Default(TGlassesReferenceFrame);
  Captured := False;
  try
    if not FFrameCapture.Capture(Video^.GetFramebufferTexture2D,
      Frame.Pixels,Frame.Width,Frame.Height,Status) then Exit;
    Captured := True;
  finally
    FLock.Acquire;
    try
      if Captured then
      begin
        FStoredKey := Key;
        FFrame := Frame;
      end;
      FReading := False;
    finally
      FLock.Release;
    end;
  end;
end;

procedure TGlassesEditorHost.ReceiveBackground(Sender: TObject);
var
  Frame: TGlassesReferenceFrame;
begin
  if TryReadFrame(FRequestedKey,Frame) then
  begin
    TTimer(Sender).Enabled := False;
    FDialog.UpdateReference(Frame);
  end
  else
    TTimer(Sender).Enabled := GetTickCount64 < FWaitUntil;
end;

procedure TGlassesEditorHost.EditGlasses(Edit: PEDIT_SECTION; Obj: OBJECT_HANDLE; Effect: PWideChar);
var
  Original: TGlassesEditValues;
  Changed: TGlassesSettings;
  Frame: TGlassesReferenceFrame;
  Key: TCaptureKey;
  EffectName: string;
  EffectHandle: EFFECT_HANDLE;
  Span: TOBJECT_LAYER_FRAME;
  Owner: HWND;
  Dpi: Integer;
  Timer: TTimer;
  CanRequest: Boolean;
begin
  if FShowing or (Edit = nil) or (Obj = nil) or (Effect = nil) or
    not Assigned(Edit^.GetObjectItemValue) or not Assigned(Edit^.SetObjectItemValue) then Exit;
  FShowing := True;
  Owner := GetActiveWindow;
  Dpi := GetDpiForWindow(Owner);
  if Dpi <= 0 then Dpi := GetDpiForSystem;
  try
    EffectName := Effect;
    Original := ReadGlassesEditValues(Edit,Obj,PWideChar(EffectName));
    Frame := Default(TGlassesReferenceFrame);
    Key := Default(TCaptureKey);
    CanRequest := False;
    if (Edit^.Info <> nil) and Assigned(Edit^.GetObjectID) and Assigned(Edit^.GetEffectID) and
      Assigned(Edit^.FindEffect) then
    begin
      EffectHandle := Edit^.FindEffect(Obj,PWideChar(EffectName));
      if EffectHandle <> nil then
      begin
        Key.SceneID := Edit^.Info^.SceneID;
        Key.Frame := Edit^.Info^.Frame;
        Key.ObjectID := Edit^.GetObjectID(Obj);
        Key.EffectID := Edit^.GetEffectID(EffectHandle);
        if (Key.ObjectID <> 0) and (Key.EffectID <> 0) then TryReadFrame(Key,Frame);
        if (Key.ObjectID <> 0) and (Key.EffectID <> 0) and
          Assigned(Edit^.SetCursorLayerFrame) and Assigned(Edit^.GetObjectLayerFrame) then
        begin
          Span := Edit^.GetObjectLayerFrame(Obj);
          CanRequest := (Key.Frame >= Span.StartFrame) and (Key.Frame <= Span.EndFrame);
          if CanRequest then
          begin
            FLock.Acquire;
            try
              FRequestedKey := Key;
              FRequested := True;
            finally
              FLock.Release;
            end;
            // 描画が同期的に行われても、取得側のロックを妨げない。
            Edit^.SetCursorLayerFrame(Edit^.Info^.Layer,Key.Frame);
            if TryReadFrame(Key,Frame) then CanRequest := False;
          end;
        end;
      end;
    end;

    FDialog := TGlassesDialog.CreateEditor(Owner,Dpi,Original.Settings,Original.ReadOnly,Frame);
    try
      if CanRequest and (Length(Frame.Pixels) = 0) then
      begin
        FWaitUntil := GetTickCount64+CaptureTimeoutMS;
        Timer := TTimer.Create(FDialog);
        Timer.Interval := 100;
        Timer.OnTimer := ReceiveBackground;
      end;
      FDialog.ShowModal;
      Changed := FDialog.Settings;
    finally
      FreeAndNil(FDialog);
    end;
    if not GlassesSettingsEqual(Original.Settings,Changed) then
      WriteGlassesEditValues(Edit,Obj,PWideChar(EffectName),Original,Changed);
  finally
    FLock.Acquire;
    try
      FRequested := False;
    finally
      FLock.Release;
    end;
    FShowing := False;
  end;
end;

end.
