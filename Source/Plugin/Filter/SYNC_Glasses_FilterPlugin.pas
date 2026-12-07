unit SYNC_Glasses_FilterPlugin;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// メディアオブジェクト「眼鏡」を登録し、各インスタンスの描画資源を管理する。

interface

uses AviUtl2FilterTypes;

const
  GLASSES_REQUIRED_VERSION = 2011600;

procedure InitializeGlassesPlugin(Version: Cardinal);
function GetGlassesFilterTable: PFILTER_PLUGIN_TABLE;
procedure ReleaseGlassesEditor;

implementation

uses System.SysUtils, System.SyncObjs, Winapi.Windows, PluginFilterTable,
  Glasses_Renderer, Glasses_Parameters, Glasses_EditorHost, Glasses_Settings,
  Glasses_ReferenceFrame;

type
  TGlassesSession = class
  private
    FLock: TCriticalSection;
    FRenderer: TGlassesRenderer;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Draw(Video: PFILTER_PROC_VIDEO);
  end;

var
  TableRegistered, CameraAPIAvailable: Boolean;
  EditorHost: TGlassesEditorHost;

procedure InitializeGlassesPlugin(Version: Cardinal);
begin
  CameraAPIAvailable := Version >= 2011700;
  if EditorHost = nil then EditorHost := TGlassesEditorHost.Create;
end;

constructor TGlassesSession.Create;
begin
  inherited;
  FLock := TCriticalSection.Create;
  FRenderer := TGlassesRenderer.Create;
end;

destructor TGlassesSession.Destroy;
begin
  FRenderer.Free;
  FLock.Free;
  inherited;
end;

procedure TGlassesSession.Draw(Video: PFILTER_PROC_VIDEO);
var
  Settings: TGlassesSettings;
  Scene: TGlassesPreviewScene;
  Capture: Boolean;
begin
  FLock.Acquire;
  try
    Settings := ReadGlassesFrame;
    Capture := Assigned(EditorHost) and
      EditorHost.CaptureBackground(Video,Settings,CameraAPIAvailable,Scene);
    try
      FRenderer.Draw(Video,Settings,CameraAPIAvailable);
    finally
      if Capture then EditorHost.CaptureRendered(Video,Scene);
    end;
  finally
    FLock.Release;
  end;
end;

function GlassesCreate(EffectID: Int64): Pointer; cdecl;
begin
  Result := nil;
  try
    Result := TGlassesSession.Create;
  except
    // 生成に失敗した場合は userdata を設定しない。
  end;
end;

procedure GlassesDestroy(EffectID: Int64; UserData: Pointer); cdecl;
begin
  try
    if Assigned(EditorHost) then EditorHost.ForgetEffect(EffectID);
    TGlassesSession(UserData).Free;
  except
    // ABI の境界を越えて Delphi 例外を伝えない。
  end;
end;

function GlassesProcVideo(Video: PFILTER_PROC_VIDEO): Byte; cdecl;
begin
  Result := 0; // DrawPoly に送出した形状に加えて標準画像が描かれるのを防ぐ。
  if (Video = nil) or (Video^.Object_ = nil) or (Video^.UserData = nil) then Exit;
  try
    TGlassesSession(Video^.UserData).Draw(Video);
  except
    on E: Exception do OutputDebugString(PWideChar('SYNC_Glasses render: '+E.Message));
  end;
end;

procedure EditGlasses(Edit: PEDIT_SECTION; Obj: OBJECT_HANDLE; Effect, Item: LPCWSTR); cdecl;
begin
  try
    if not Assigned(EditorHost) then
      raise EInvalidOp.Create('AviUtl2の編集APIを取得できませんでした。');
    EditorHost.EditGlasses(Edit,Obj,Effect);
  except
    on E: Exception do MessageBox(GetActiveWindow,PWideChar(E.Message),'眼鏡の設定',MB_OK or MB_ICONERROR);
  end;
end;

function GetGlassesFilterTable: PFILTER_PLUGIN_TABLE;
begin
  Result := GetPluginTable;
  if TableRegistered then Exit;
  SetupPluginTable(FILTER_FLAG_VIDEO or FILTER_FLAG_INPUT or FILTER_FLAG_USERDATA,
    '眼鏡','SYNC','眼鏡 / SYNC_Glasses v0.1.12',GlassesProcVideo,nil);
  RegisterGlassesParameters(EditGlasses);
  Result^.Func_Create := GlassesCreate;
  Result^.Func_Destroy := GlassesDestroy;
  TableRegistered := True;
end;

procedure ReleaseGlassesEditor;
begin
  FreeAndNil(EditorHost);
end;

end.
