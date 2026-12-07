unit Glasses_EditorHost;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// AviUtl2の背景と眼鏡を採取し、編集中のプレビューと確定時の保存を担当する。

interface

uses System.Classes, System.SyncObjs, Vcl.ExtCtrls,
  AviUtl2FilterTypes, Glasses_Settings, Glasses_Parameters,
  Glasses_ReferenceFrame, Glasses_Dialog, SYNC_MusicStudio_FramebufferCapture;

type
  TGlassesEditorHost = class
  private type
    TCaptureKey = record
      SceneID, Frame: Integer;    // 親シーンと起点フレームの識別子。
      ObjectID, EffectID: Int64;  // 選択中の眼鏡を同じフレームの他オブジェクトと区別する。
      function Matches(const Other: TCaptureKey): Boolean;
      class function ReadFromVideo(Video: PFILTER_PROC_VIDEO; out Key: TCaptureKey): Boolean; static;
    end;
  private
    FFrameCapture: TMusicStudioFramebufferCapture;
    FLock: TCriticalSection;
    FReading, FEditing: Boolean; // 採取中と編集中の競合をFLockで防ぐ。
    FStoredKey: TCaptureKey;
    FStoredScene: TGlassesPreviewScene; // 描画スレッドが採取し、編集スレッドへ画素を渡す。
    FNextSampleTick: UInt64;
    FShowing: Boolean;
    FOriginal: TGlassesEditValues;
    FEditorScene: TGlassesPreviewScene;
    FDialog: TGlassesDialog;
    FTimer: TTimer;
    procedure SettingsChanged(Sender: TObject);
    procedure RefreshPreview(Sender: TObject);
  public
    constructor Create;
    destructor Destroy; override;
    // AviUtl2が破棄するエフェクトの採取画像を無効にする。
    procedure ForgetEffect(EffectID: Int64);
    // ホストの編集コールバック中に画面を開き、閉じる際に差分を保存する。
    procedure EditGlasses(Edit: PEDIT_SECTION; Obj: OBJECT_HANDLE; Effect: PWideChar);
    // 描画前のフレームを採取する。成功したら同じ描画コールバックでCaptureRenderedを呼ぶ。
    function CaptureBackground(Video: PFILTER_PROC_VIDEO; const Settings: TGlassesSettings;
      HasCameraAPI: Boolean; out Scene: TGlassesPreviewScene): Boolean;
    // 描画後の画像を組にして共有し、採取枠を解放する。
    procedure CaptureRendered(Video: PFILTER_PROC_VIDEO; var Scene: TGlassesPreviewScene);
  end;

implementation

uses Winapi.Windows, System.SysUtils;

const
  SampleIntervalMS = 160;
  PreviewIntervalMS = 42;

function TGlassesEditorHost.TCaptureKey.Matches(const Other: TCaptureKey): Boolean;
begin
  Result := (SceneID = Other.SceneID) and (Frame = Other.Frame) and
    (ObjectID = Other.ObjectID) and (EffectID = Other.EffectID);
end;

class function TGlassesEditorHost.TCaptureKey.ReadFromVideo(Video: PFILTER_PROC_VIDEO;
  out Key: TCaptureKey): Boolean;
begin
  Result := False;
  if (Video^.Scene = nil) or (Video^.Scene^.OriginID <> Video^.Scene^.ID) or
    ((Video^.Scene^.Flag and SCENE_FLAG_REFERENCE_FRAME) <> 0) then Exit;
  Key.SceneID := Video^.Scene^.ID;
  Key.Frame := Video^.Object_^.OriginFrame;
  Key.ObjectID := Video^.Object_^.ID;
  Key.EffectID := Video^.Object_^.EffectID;
  Result := (Key.ObjectID <> 0) and (Key.EffectID <> 0);
end;

constructor TGlassesEditorHost.Create;
begin
  inherited;
  FLock := TCriticalSection.Create;
  FFrameCapture := TMusicStudioFramebufferCapture.Create;
end;

destructor TGlassesEditorHost.Destroy;
begin
  FFrameCapture.Free;
  FLock.Free;
  inherited;
end;

procedure TGlassesEditorHost.ForgetEffect(EffectID: Int64);
begin
  FLock.Acquire;
  try
    if FStoredKey.EffectID = EffectID then FStoredScene := Default(TGlassesPreviewScene);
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

function TGlassesEditorHost.CaptureBackground(Video: PFILTER_PROC_VIDEO;
  const Settings: TGlassesSettings; HasCameraAPI: Boolean; out Scene: TGlassesPreviewScene): Boolean;
var
  Key: TCaptureKey;
  Pose: TOBJECT_IMAGE_PARAM;
  Status: string;
  NowTick: UInt64;
begin
  Result := False;
  if not Assigned(Video^.GetFramebufferTexture2D) or not TCaptureKey.ReadFromVideo(Video,Key) or
    not IsCurrentEditorFrame(Video) then Exit;
  NowTick := GetTickCount64;
  FLock.Acquire;
  try
    if FReading or FEditing or (NowTick < FNextSampleTick) then Exit;
    FReading := True;
    FNextSampleTick := NowTick+SampleIntervalMS;
  finally
    FLock.Release;
  end;
  try
    Scene := Default(TGlassesPreviewScene);
    Scene.Output.SX := 1;
    Scene.Output.SY := 1;
    Scene.Output.SZ := 1;
    Scene.Output.Alpha := 1;
    if Assigned(Video^.GetOutputImageParam) and Video^.GetOutputImageParam(nil,0,@Pose,SizeOf(Pose)) then
      Scene.Output := Pose;
    Scene.Camera := (Video^.Object_^.Flag and OBJECT_FLAG_CAMERA_TARGET) <> 0;
    if HasCameraAPI and Assigned(Video^.GetCameraMode) then Scene.Camera := Video^.GetCameraMode() <> 0;
    Scene.Settings := Settings;
    Result := FFrameCapture.Capture(Video^.GetFramebufferTexture2D,
      Scene.Background.Pixels,Scene.Background.Width,Scene.Background.Height,Status);
  finally
    if not Result then
    begin
      FLock.Acquire;
      try
        FReading := False;
      finally
        FLock.Release;
      end;
    end;
  end;
end;

procedure TGlassesEditorHost.CaptureRendered(Video: PFILTER_PROC_VIDEO; var Scene: TGlassesPreviewScene);
var
  Key: TCaptureKey;
  Status: string;
begin
  try
    FFrameCapture.Capture(Video^.GetFramebufferTexture2D,
      Scene.Rendered.Pixels,Scene.Rendered.Width,Scene.Rendered.Height,Status);
  finally
    FLock.Acquire;
    try
      if not FEditing and TCaptureKey.ReadFromVideo(Video,Key) then
      begin
        FStoredKey := Key;
        FStoredScene := Scene;
      end;
      FReading := False;
    finally
      FLock.Release;
    end;
  end;
end;

procedure TGlassesEditorHost.SettingsChanged(Sender: TObject);
begin
  if FTimer <> nil then FTimer.Enabled := True;
end;

procedure TGlassesEditorHost.RefreshPreview(Sender: TObject);
var
  Edited, Settings: TGlassesSettings;
  Track: TGlassesTrack;
begin
  FTimer.Enabled := False;
  Edited := FDialog.Settings;
  if GlassesSettingsEqual(Edited,FOriginal.Settings) then
  begin
    FDialog.UpdateScene(FEditorScene,FEditorScene.Settings,False);
    Exit;
  end;

  Settings := Edited;
  // 設定画面が始点を表示する移動トラックは、採取フレームで実際に描いた値を使う。
  for Track := Low(TGlassesTrack) to High(TGlassesTrack) do
    if Track in FOriginal.ReadOnly then Settings.Values[Track] := FEditorScene.Settings.Values[Track];
  FDialog.UpdateScene(FEditorScene,Settings,True);
end;

procedure TGlassesEditorHost.EditGlasses(Edit: PEDIT_SECTION; Obj: OBJECT_HANDLE; Effect: PWideChar);
var
  Changed: TGlassesSettings;
  Key: TCaptureKey;
  EffectName: string;
  EffectHandle: EFFECT_HANDLE;
  Owner: HWND;
  Dpi: Integer;
  Reference: TGlassesReferenceFrame;
begin
  if FShowing or (Edit = nil) or (Obj = nil) or (Effect = nil) or
    not Assigned(Edit^.GetObjectItemValue) or not Assigned(Edit^.SetObjectItemValue) then Exit;
  FShowing := True;
  try
    EffectName := Effect;
    FOriginal := ReadGlassesEditValues(Edit,Obj,PWideChar(EffectName));
    Key := Default(TCaptureKey);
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
      end;
    end;
    FLock.Acquire;
    try
      FEditing := True;
      if FStoredKey.Matches(Key) then FEditorScene := FStoredScene;
    finally
      FLock.Release;
    end;

    Reference := FEditorScene.Rendered;
    if Length(Reference.Pixels) = 0 then Reference := FEditorScene.Background;
    Owner := GetActiveWindow;
    Dpi := GetDpiForWindow(Owner);
    if Dpi <= 0 then Dpi := GetDpiForSystem;
    FDialog := TGlassesDialog.CreateEditor(Owner,Dpi,FOriginal.Settings,FOriginal.ReadOnly,Reference);
    try
      if Length(FEditorScene.Background.Pixels) > 0 then
      begin
        FTimer := TTimer.Create(FDialog);
        FTimer.Enabled := False;
        FTimer.Interval := PreviewIntervalMS;
        FTimer.OnTimer := RefreshPreview;
        FDialog.OnSettingsChange := SettingsChanged;
        RefreshPreview(FTimer);
      end;
      FDialog.ShowModal;
      Changed := FDialog.Settings;
    finally
      FTimer := nil;
      FreeAndNil(FDialog);
    end;
    if not GlassesSettingsEqual(FOriginal.Settings,Changed) then
      WriteGlassesEditValues(Edit,Obj,PWideChar(EffectName),FOriginal,Changed);
  finally
    FLock.Acquire;
    try
      FEditing := False;
      FNextSampleTick := 0;
    finally
      FLock.Release;
    end;
    FEditorScene := Default(TGlassesPreviewScene);
    FOriginal := Default(TGlassesEditValues);
    FShowing := False;
  end;
end;

end.
