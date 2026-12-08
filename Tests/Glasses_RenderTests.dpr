program Glasses_RenderTests;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// 本番AUF2を読み込む模擬ホスト。登録と描画、専用画面からの保存を検査する。

{$APPTYPE CONSOLE}
{$POINTERMATH ON}

uses
  System.SysUtils, System.Classes, System.Types, System.Math, System.Hash, System.IOUtils,
  System.Generics.Collections,
  Winapi.Windows, Winapi.Messages, Winapi.CommCtrl, Winapi.D3D11, Winapi.D3DCommon, Winapi.DXGIFormat,
  Vcl.Graphics, Vcl.Imaging.pngimage,
  AviUtl2FilterTypes in '..\Source\Lib\AviUtl2FilterTypes.pas',
  Glasses_Settings in '..\Source\Common\Glasses_Settings.pas',
  Glasses_Mesh in '..\Source\Common\Glasses_Mesh.pas',
  Glasses_Model in '..\Source\Common\Glasses_Model.pas',
  Glasses_ModelTests in 'Glasses_ModelTests.pas';

type
  TInitialize = function(Version: Cardinal): Byte; cdecl;
  TRequired = function: Cardinal; cdecl;
  TGetTable = function: PFILTER_PLUGIN_TABLE; cdecl;
  TUninitialize = procedure; cdecl;
  PVertex = ^TVertexColorNorm;
  PItemHeader = ^TItemHeader;
  TItemHeader = record
    Kind, Name: PWideChar;
  end;

var
  Table: PFILTER_PLUGIN_TABLE;
  HostEdit: TEDIT_SECTION;
  HostInfo: TEDIT_INFO;
  Scene: TSCENE_INFO;
  Framebuffer: ID3D11Texture2D;
  LiveEditPending: Boolean;
  NextLensBox: HWND;
  PreviewBeforeEdit: string;
  LiveDeadline: UInt64;
  BackgroundReads, RenderedReads: Integer;
  Captured: TMemoryStream;
  SettingsText: TDictionary<string,UTF8String>;
  Video: TFILTER_PROC_VIDEO;
  Obj: TOBJECT_INFO;
  Output: TOBJECT_IMAGE_PARAM;
  CameraMode, CameraCalls, DrawCalls, Writes, DialogAction: Integer;
  Culling, HasImage, HasAnchor, CancelSubmission, UIActionDone: Boolean;
  UIError, SnapshotPath: string;

const
  PresetNames: array[10..12] of string = ('スモーク','アンバー','クリア');
  PresetTransparency: array[10..12] of Integer = (28,60,96);
  SavedTransparency: array[10..12] of UTF8String = ('47','60','96');
  PresetColors: array[10..14] of UTF8String = ('262b34','b87532','eff7fa','262b34','b87532');
  GradientPresetNames: array[13..14] of string = ('スモーク（グラデ）','アンバー（グラデ）');
  GradientPresetTop: array[13..14] of Integer = (28,60);
  GradientPresetBottom: array[13..14] of Integer = (90,94);

procedure Check(Condition: Boolean; const Description: string);
begin
  if not Condition then raise Exception.Create(Description);
end;

function FindItem(const Name: string): Pointer;
var
  Entry: PPointer;
begin
  Entry := PPointer(Table^.Items);
  while Entry^ <> nil do
  begin
    if string(PItemHeader(Entry^)^.Name) = Name then Exit(Entry^);
    Inc(Entry);
  end;
  raise Exception.Create('Missing item: '+Name);
end;

procedure SetImage(Buffer: PPIXEL_RGBA; Width, Height: Integer); cdecl;
begin
  HasImage := (Buffer <> nil) and (Width = 1) and (Height = 1) and (Buffer^.A = 255);
end;

procedure SetAnchor(Width, Height: Integer); cdecl;
begin
  HasAnchor := (Width > 100*ExpectedModelScale) and (Height > 30*ExpectedModelScale);
end;

procedure SetCulling(Value: Boolean); cdecl;
begin
  Culling := Value;
end;

function GetOutput(Handle: OBJECT_HANDLE; Offset: Double; Param: POBJECT_IMAGE_PARAM;
  Size: Integer): Boolean; cdecl;
begin
  if (Handle <> nil) or (Offset <> 0) or (Size <> SizeOf(Output)) then Exit(False);
  Param^ := Output;
  Result := True;
end;

function GetCamera: Integer; cdecl;
begin
  Inc(CameraCalls);
  Result := CameraMode;
end;

function DrawPoly(VertexType: Integer; Buffer: Pointer; Count: Integer; Resource: LPCWSTR): Boolean; cdecl;
begin
  Inc(DrawCalls);
  if not (HasImage and HasAnchor and Culling and (Resource = nil) and (Buffer <> nil) and
    (VertexType = VERTEX_TRIANGLE_COLOR_NORM) and (Count > 0) and
    (Count <= 12288) and (Count mod 3 = 0)) then Exit(False);
  Captured.WriteBuffer(Buffer^,Count*SizeOf(TVertexColorNorm));
  Result := not CancelSubmission;
end;

procedure DrawFrame;
begin
  HasImage := False;
  HasAnchor := False;
  DrawCalls := 0;
  CameraCalls := 0;
  Captured.Clear;
  Check(Table^.Func_Proc_Video(@Video) = 0,'Duplicate standard texture');
  Check(HasImage and HasAnchor and not Culling,'Draw state was not restored');
end;

procedure CheckSorted(const Axis: TVec3);
var
  J, Count: Integer;
  Depth, Before: Double;
  V: PVertex;
begin
  Before := MaxSingle;
  V := Captured.Memory;
  Count := Captured.Size div (SizeOf(TVertexColorNorm)*3);
  for J := 1 to Count do
  begin
    Depth := (V[0].X+V[1].X+V[2].X)*Axis.X+(V[0].Y+V[1].Y+V[2].Y)*Axis.Y+
      (V[0].Z+V[1].Z+V[2].Z)*Axis.Z;
    Check(Depth <= Before+0.001,'Painter ordering changed');
    Before := Depth;
    Inc(V,3);
  end;
end;

function GetItem(Handle: OBJECT_HANDLE; Effect, Name: LPCWSTR): PAnsiChar; cdecl;
var
  Value: UTF8String;
begin
  Result := nil;
  if (Handle <> @Obj) or (string(Effect) <> '眼鏡@SYNC_Glasses') then Exit;
  if SettingsText.TryGetValue(Name,Value) then Result := PAnsiChar(Value);
end;

function SetItem(Handle: OBJECT_HANDLE; Effect, Name: LPCWSTR; Value: PAnsiChar): Boolean; cdecl;
var
  Choice: Integer;
  Item: PFILTER_ITEM_SELECT;
  RGBHex: Cardinal;
begin
  Result := (Handle = @Obj) and (string(Effect) = '眼鏡@SYNC_Glasses');
  if not Result then Exit;
  if (string(Name) = RimName) or (string(Name) = LensName) or (string(Name) = LensOpacityName) then
  begin
    Item := FindItem(Name);
    Choice := 0;
    while (Item^.List[Choice].Name <> nil) and
      (UTF8String(Item^.List[Choice].Name) <> UTF8String(Value)) do Inc(Choice);
    if Item^.List[Choice].Name = nil then Exit(False);
    Item^.Value := Item^.List[Choice].Value;
  end
  else if not SettingsText.ContainsKey(Name) and (string(Name) <> Tracks[gtTransparencyTop].Name) and
    (string(Name) <> Tracks[gtTransparencyBottom].Name) and (string(Name) <> Tracks[gtBodyScale].Name) then Exit(False);
  SettingsText.AddOrSetValue(Name,UTF8String(Value));
  Inc(Writes);
  if (string(Name) = Tracks[gtBridgeWidth].Name) or (string(Name) = Tracks[gtTransparency].Name) or
    (string(Name) = Tracks[gtTransparencyTop].Name) or (string(Name) = Tracks[gtTransparencyBottom].Name) or
    (string(Name) = Tracks[gtBodyScale].Name) then
    PFILTER_ITEM_TRACK(FindItem(Name))^.Value := StrToFloat(UTF8ToString(UTF8String(Value)),TFormatSettings.Invariant)
  else if string(Name) = Materials[gmLens].Name then
  begin
    RGBHex := StrToInt('$'+UTF8ToString(UTF8String(Value)));
    with PFILTER_ITEM_COLOR(FindItem(Name))^ do
    begin
      R := Byte(RGBHex shr 16);
      G := Byte((RGBHex shr 8) and 255);
      B := Byte(RGBHex and 255);
    end;
  end;
end;

function MockFocusObject: OBJECT_HANDLE; cdecl;
begin
  Result := @Obj;
end;

function MockFindEffect(Handle: OBJECT_HANDLE; Effect: LPCWSTR): EFFECT_HANDLE; cdecl;
begin
  Result := nil;
  if (Handle = @Obj) and (string(Effect) = '眼鏡@SYNC_Glasses') then Result := @Video;
end;

function MockObjectID(Handle: OBJECT_HANDLE): Int64; cdecl;
begin
  Result := 0;
  if Handle = @Obj then Result := Obj.ID;
end;

function MockEffectID(Effect: EFFECT_HANDLE): Int64; cdecl;
begin
  Result := 0;
  if Effect = @Video then Result := Obj.EffectID;
end;

function MockFramebuffer: Pointer; cdecl;
begin
  if DrawCalls = 0 then Inc(BackgroundReads)
  else Inc(RenderedReads);
  Result := Pointer(Framebuffer);
end;

procedure PrepareMockFramebuffer;
var
  Device: ID3D11Device;
  Context: ID3D11DeviceContext;
  FeatureLevel: D3D_FEATURE_LEVEL;
  Desc: D3D11_TEXTURE2D_DESC;
  Data: D3D11_SUBRESOURCE_DATA;
  Pixels: TArray<TPIXEL_RGBA>;
  X, Y: Integer;
  P: ^TPIXEL_RGBA;
begin
  Check(D3D11CreateDevice(nil,D3D_DRIVER_TYPE_WARP,0,0,nil,0,D3D11_SDK_VERSION,
    Device,FeatureLevel,Context) >= 0,'Create WARP D3D11 device');
  Desc := Default(D3D11_TEXTURE2D_DESC);
  Desc.Width := 560;
  Desc.Height := 360;
  Desc.MipLevels := 1;
  Desc.ArraySize := 1;
  Desc.Format := DXGI_FORMAT_B8G8R8A8_UNORM;
  Desc.SampleDesc.Count := 1;
  Desc.Usage := D3D11_USAGE_DEFAULT;
  SetLength(Pixels,Desc.Width*Desc.Height);
  for Y := 0 to Integer(Desc.Height)-1 do
    for X := 0 to Integer(Desc.Width)-1 do
    begin
      P := @Pixels[Y*Integer(Desc.Width)+X];
      P^.R := 156;
      P^.G := 121;
      P^.B := 83;
      P^.A := 255;
      if Sqr((X-280)/122)+Sqr((Y-204)/154) < 1 then
      begin
        P^.B := 223;
        P^.G := 213;
        P^.R := 178;
      end;
      if ((Sqr(X-246)+Sqr(Y-166)<170) or (Sqr(X-309)+Sqr(Y-166)<170)) then
      begin
        P^.B := 54;
        P^.G := 51;
        P^.R := 65;
      end;
    end;
  Data := Default(D3D11_SUBRESOURCE_DATA);
  Data.pSysMem := @Pixels[0];
  Data.SysMemPitch := Desc.Width*SizeOf(TPIXEL_RGBA);
  Check(Device.CreateTexture2D(Desc,@Data,Framebuffer) >= 0,'Create D3D11 background frame');
  Scene.Width := Desc.Width;
  Scene.Height := Desc.Height;
  Scene.ID := 7;
  Scene.OriginID := Scene.ID;
  Obj.ID := 40;
  Obj.Handle := @Obj;
  Obj.EffectID := 11;
  Obj.EffectLayer := 9;
  Obj.OriginFrame := 120;
  HostInfo.SceneID := Scene.ID;
  HostInfo.Frame := Obj.OriginFrame;
  HostInfo.Layer := Obj.EffectLayer+3;
  HostEdit.Info := @HostInfo;
  HostEdit.GetObjectItemValue := GetItem;
  HostEdit.SetObjectItemValue := SetItem;
  HostEdit.GetFocusObject := MockFocusObject;
  HostEdit.FindEffect := MockFindEffect;
  HostEdit.GetObjectID := MockObjectID;
  HostEdit.GetEffectID := MockEffectID;
  Video.Scene := @Scene;
  Video.Edit := @HostEdit;
  Video.GetFramebufferTexture2D := MockFramebuffer;
end;

function WindowText(Window: HWND): string;
var
  Buffer: array[0..255] of WideChar;
begin
  GetWindowText(Window,Buffer,Length(Buffer));
  Result := Buffer;
end;

function WindowClass(Window: HWND): string;
var
  Buffer: array[0..255] of WideChar;
begin
  GetClassName(Window,Buffer,Length(Buffer));
  Result := Buffer;
end;

function VisibleChild(Parent: HWND; const ClassName, Title: string): HWND;
var
  Child, Match: HWND;
begin
  Result := 0;
  Child := FindWindowEx(Parent,0,nil,nil);
  while Child <> 0 do
  begin
    if IsWindowVisible(Child) and ((ClassName = '') or (WindowClass(Child) = ClassName)) and
      ((Title = '') or (WindowText(Child) = Title)) then Exit(Child);
    Match := VisibleChild(Child,ClassName,Title);
    if Match <> 0 then Exit(Match);
    Child := FindWindowEx(Parent,Child,nil,nil);
  end;
end;

function PrintWindow(Window: HWND; DC: HDC; Flags: UINT): BOOL; stdcall; external 'user32.dll';

procedure CaptureWindow(Window: HWND; const FileName: string);
var
  Bitmap: Vcl.Graphics.TBitmap;
  Png: TPngImage;
  Bounds: TRect;
  Preview: HWND;
  Sample: TPoint;
  ActualColor: TColor;
  Fit, ImageWidth, ImageHeight: Double;
begin
  GetWindowRect(Window,Bounds);
  Bitmap := Vcl.Graphics.TBitmap.Create;
  Png := TPngImage.Create;
  try
    Bitmap.PixelFormat := pf24bit;
    Bitmap.SetSize(Bounds.Right-Bounds.Left,Bounds.Bottom-Bounds.Top);
    Check(PrintWindow(Window,Bitmap.Canvas.Handle,0),'Window capture failed');
    Preview := VisibleChild(Window,'TGlassesPreview','');
    Check(Preview <> 0,'Preview surface');
    GetWindowRect(Preview,Bounds);
    Fit := Min((Bounds.Width-2)/Scene.Width,(Bounds.Height-2)/Scene.Height);
    ImageWidth := Scene.Width*Fit;
    ImageHeight := Scene.Height*Fit;
    Sample := Point(Bounds.Left+Round((Bounds.Width-ImageWidth)/2+ImageWidth*0.10),
      Bounds.Top+Round((Bounds.Height-ImageHeight)/2+ImageHeight*0.15));
    GetWindowRect(Window,Bounds);
    ActualColor := ColorToRGB(Bitmap.Canvas.Pixels[Sample.X-Bounds.Left,Sample.Y-Bounds.Top]);
    Png.Assign(Bitmap);
    Png.SaveToFile(FileName);
    Check(ActualColor = TColor(RGB(83,121,156)),Format(
      'GPU frame color in preview was %x, expected %x',[ActualColor,RGB(83,121,156)]));
  finally
    Png.Free;
    Bitmap.Free;
  end;
end;

function PreviewHash(Window: HWND; SampleColor: PCardinal = nil; SampleX: Integer = 0;
  SampleY: Integer = 0): string;
var
  Preview: HWND;
  Bounds: TRect;
  Bitmap: Vcl.Graphics.TBitmap;
  Stream: TMemoryStream;
begin
  Preview := VisibleChild(Window,'TGlassesPreview','');
  Check(Preview <> 0,'Preview surface');
  GetClientRect(Preview,Bounds);
  Bitmap := Vcl.Graphics.TBitmap.Create;
  Stream := TMemoryStream.Create;
  try
    Bitmap.PixelFormat := pf24bit;
    Bitmap.SetSize(Bounds.Width,Bounds.Height);
    Check(PrintWindow(Preview,Bitmap.Canvas.Handle,1),'Preview capture failed');
    if SampleColor <> nil then SampleColor^ := Cardinal(ColorToRGB(Bitmap.Canvas.Pixels[SampleX,SampleY]));
    Bitmap.SaveToStream(Stream);
    Stream.Position := 0;
    Result := THashSHA2.GetHashString(Stream);
  finally
    Stream.Free;
    Bitmap.Free;
  end;
end;

function TrackbarFor(Window: HWND; Track: TGlassesTrack): HWND;
var
  ParentPage: HWND;
  MinTick, MaxTick: Integer;
begin
  Result := VisibleChild(Window,'TDarkHorizontalTrackBar','');
  if Result = 0 then Exit;
  ParentPage := GetParent(Result);
  MinTick := Round(Tracks[Track].Minimum/Tracks[Track].Step);
  MaxTick := Round(Tracks[Track].Maximum/Tracks[Track].Step);
  while (Result <> 0) and ((SendMessage(Result,TBM_GETRANGEMIN,0,0) <> MinTick) or
    (SendMessage(Result,TBM_GETRANGEMAX,0,0) <> MaxTick)) do
    Result := FindWindowEx(ParentPage,Result,'TDarkHorizontalTrackBar',nil);
end;

procedure CheckPreviewPicking(Window, Toolbar: HWND);
var
  Preview, KindIcon: HWND;
  Bounds: TRect;
  Bridge, Lens, PanEnd, WheelPoint: TPoint;
  Scale: Double;
  Before, Zoomed: string;
  BeforeColor, SelectedColor: Cardinal;

  procedure Click(Control: HWND; const Point: TPoint);
  begin
    SendMessage(Control,WM_LBUTTONDOWN,MK_LBUTTON,MakeLParam(Point.X,Point.Y));
    SendMessage(Control,WM_LBUTTONUP,0,MakeLParam(Point.X,Point.Y));
  end;

begin
  Preview := VisibleChild(Window,'TGlassesPreview','');
  KindIcon := VisibleChild(Toolbar,'TToolbarIconItem',GroupNames[ggKind]);
  Check((Preview <> 0) and (KindIcon <> 0),'Preview or toolbar icon missing');
  GetClientRect(Preview,Bounds);
  Scale := Min((Bounds.Width-2)/Scene.Width,(Bounds.Height-2)/Scene.Height);
  Bridge := Point(Bounds.Width div 2,Round(Bounds.Height/2+Output.Y*Scale));
  Lens := Point(Round(Bridge.X+42*ExpectedModelScale*Output.SX*Scale),
    Round(Bridge.Y+10*ExpectedModelScale*Output.SY*Scale));

  Before := PreviewHash(Window,@BeforeColor,Bridge.X,Bridge.Y);
  Click(Preview,Bridge);
  Check(TrackbarFor(Window,gtBridgeWidth) <> 0,'Clicking the bridge did not open its page');
  Check(PreviewHash(Window,@SelectedColor,Bridge.X,Bridge.Y) <> Before,'The selected bridge did not show an outline');
  Check(SelectedColor = BeforeColor,'Selection outline covered the bridge');
  CaptureWindow(Window,TPath.Combine(ExtractFilePath(SnapshotPath),'PreviewSelection.png'));

  Click(Preview,Lens);
  Check(TrackbarFor(Window,gtLensWidth) <> 0,'Clicking the lens did not open its page');
  CaptureWindow(Window,TPath.Combine(ExtractFilePath(SnapshotPath),'PreviewLensSelection.png'));
  Click(KindIcon,Point(10,10));
  Check(PreviewHash(Window) = Before,'Changing to the type page did not clear the outline');

  PanEnd := Point(Bridge.X+28,Bridge.Y+18);
  SendMessage(Preview,WM_LBUTTONDOWN,MK_LBUTTON,MakeLParam(Bridge.X,Bridge.Y));
  SendMessage(Preview,WM_MOUSEMOVE,MK_LBUTTON,MakeLParam(PanEnd.X,PanEnd.Y));
  SendMessage(Preview,WM_LBUTTONUP,0,MakeLParam(PanEnd.X,PanEnd.Y));
  Check(TrackbarFor(Window,gtBodyScale) <> 0,'Dragging unexpectedly switched pages');
  Check(PreviewHash(Window) <> Before,'Dragging did not pan the image');

  WheelPoint := PanEnd;
  ClientToScreen(Preview,WheelPoint);
  Before := PreviewHash(Window);
  SendMessage(Preview,WM_MOUSEWHEEL,MakeWParam(0,120),MakeLParam(WheelPoint.X,WheelPoint.Y));
  Zoomed := PreviewHash(Window);
  Check(Zoomed <> Before,'Wheel zoom no longer works');
  Click(Preview,PanEnd);
  Check(TrackbarFor(Window,gtBridgeWidth) <> 0,'Picking did not follow the panned and zoomed image');
  Click(Preview,Point(6,6));
  Check(PreviewHash(Window) = Zoomed,'Clicking the background did not clear the outline');
  Check(TrackbarFor(Window,gtBridgeWidth) <> 0,'Clicking the background switched pages');
end;

function ChoiceBox(Window: HWND; const FirstOption: string): HWND;
var
  Text: array[0..255] of WideChar;
begin
  Result := VisibleChild(Window,'TDarkComboBox','');
  while Result <> 0 do
  begin
    if (SendMessage(Result,CB_GETLBTEXT,0,LPARAM(@Text)) >= 0) and
      (string(Text) = FirstOption) then Exit;
    Result := FindWindowEx(GetParent(Result),Result,'TDarkComboBox',nil);
  end;
end;

procedure SelectChoice(Box: HWND; Index: Integer);
begin
  SendMessage(Box,CB_SETCURSEL,Index,0);
  SendMessage(GetParent(Box),WM_COMMAND,MakeLong(Word(GetDlgCtrlID(Box)),CBN_SELCHANGE),Box);
end;

procedure OperateLensPreset(Window: HWND);
var
  I: Integer;
  Button, Slider, BottomSlider, OpacityBox: HWND;
  SliderBounds, BottomBounds: TRect;
begin
  Slider := TrackbarFor(Window,gtTransparency);
  Check(Slider <> 0,'Lens transparency slider');
  for I := Low(PresetNames) to High(PresetNames) do
  begin
    Button := VisibleChild(Window,'TDarkButton',PresetNames[I]);
    Check(Button <> 0,'Lens preset button');
    Check(IsWindowEnabled(Button) = (DialogAction < 13),'Animated uniform transparency preset availability');
  end;
  for I := Low(GradientPresetNames) to High(GradientPresetNames) do
  begin
    Button := VisibleChild(Window,'TDarkButton',GradientPresetNames[I]);
    Check((Button <> 0) and (IsWindowEnabled(Button) = (DialogAction < 15)),
      'Animated gradient transparency preset availability');
  end;
  if DialogAction = 15 then
  begin
    PostMessage(Window,WM_CLOSE,0,0);
    Exit;
  end;
  if DialogAction in [10..12] then
  begin
    Button := VisibleChild(Window,'TDarkButton',PresetNames[DialogAction]);
    if DialogAction = 10 then PreviewBeforeEdit := PreviewHash(Window);
    SendMessage(Button,WM_LBUTTONDOWN,MK_LBUTTON,MakeLParam(10,10));
    SendMessage(Button,WM_LBUTTONUP,0,MakeLParam(10,10));
    Check(SendMessage(Slider,TBM_GETPOS,0,0) = PresetTransparency[DialogAction],
      'Lens preset did not move the transparency slider');
    if DialogAction = 10 then
    begin
      LiveDeadline := GetTickCount64+1800;
      LiveEditPending := True;
      Exit;
    end;
  end
  else
  begin
    OpacityBox := ChoiceBox(Window,LensOpacityNames[lomUniform]);
    Check(OpacityBox <> 0,'Lens opacity mode selector');
    if DialogAction = 13 then
      Check(not IsWindowEnabled(Slider) and (SendMessage(OpacityBox,CB_GETCURSEL,0,0) = Ord(lomUniform)),
        'Legacy uniform transparency should be animated and selected');
    PreviewBeforeEdit := PreviewHash(Window);
    Button := VisibleChild(Window,'TDarkButton',GradientPresetNames[DialogAction]);
    SendMessage(Button,WM_LBUTTONDOWN,MK_LBUTTON,MakeLParam(10,10));
    SendMessage(Button,WM_LBUTTONUP,0,MakeLParam(10,10));
    Check(SendMessage(OpacityBox,CB_GETCURSEL,0,0) = Ord(lomGradient),'Gradient preset did not select gradient mode');
    Slider := TrackbarFor(Window,gtTransparencyTop);
    BottomSlider := FindWindowEx(GetParent(Slider),Slider,'TDarkHorizontalTrackBar',nil);
    Check((Slider <> 0) and (BottomSlider <> 0) and IsWindowVisible(BottomSlider),
      'Gradient transparency sliders were not shown');
    GetWindowRect(Slider,SliderBounds);
    GetWindowRect(BottomSlider,BottomBounds);
    if SliderBounds.Top > BottomBounds.Top then
    begin
      Button := Slider;
      Slider := BottomSlider;
      BottomSlider := Button;
    end;
    Check((SendMessage(Slider,TBM_GETPOS,0,0) = GradientPresetTop[DialogAction]) and
      (SendMessage(BottomSlider,TBM_GETPOS,0,0) = GradientPresetBottom[DialogAction]),
      'Gradient preset did not update both sliders');
    if DialogAction = 13 then
    begin
      SendMessage(Slider,TBM_SETPOS,1,18);
      SendMessage(GetParent(Slider),WM_HSCROLL,SB_THUMBPOSITION,Slider);
      SendMessage(BottomSlider,TBM_SETPOS,1,88);
      SendMessage(GetParent(BottomSlider),WM_HSCROLL,SB_THUMBPOSITION,BottomSlider);
      SelectChoice(OpacityBox,Ord(lomUniform));
      Check(not IsWindowVisible(Slider) and not IsWindowVisible(BottomSlider),
        'Uniform opacity should hide gradient sliders');
      SelectChoice(OpacityBox,Ord(lomGradient));
      Check((SendMessage(Slider,TBM_GETPOS,0,0) = 18) and (SendMessage(BottomSlider,TBM_GETPOS,0,0) = 88),
        'Switching opacity mode reset the customized gradient values');
    end;
    LiveDeadline := GetTickCount64+1800;
    LiveEditPending := True;
    Exit;
  end;
  PostMessage(Window,WM_CLOSE,0,0);
end;

procedure OperateDialog(Window: HWND);
var
  Toolbar, Icon, Slider, ParentPage, OriginBox, RimBox, LensBox, CloseButton: HWND;
  Group: TGlassesGroup;
  Track: TGlassesTrack;
  NewValue: Double;
  ExpectedChoice, NewChoice: Integer;
  FirstOption, DepthPreviewName: string;
  RimBounds, LensBounds: TRect;
begin
  Check(VisibleChild(Window,'TDarkButton','閉じる') <> 0,'Dark close button');
  Check(VisibleChild(Window,'TButton','キャンセル') = 0,'Cancel button must be removed');
  Check(VisibleChild(Window,'TDarkButton','正面') = 0,'Standalone preview controls must be removed');
  if DialogAction = 17 then
  begin
    Check(VisibleChild(Window,'TGlassesPreview','') <> 0,'Preview without a frame');
    PostMessage(Window,WM_CLOSE,0,0);
    Exit;
  end;
  Check(VisibleChild(Window,'TGlassesPageList','') = 0,'Sidebar list must be removed');
  Toolbar := VisibleChild(Window,'TToolbarButtons','');
  Check(Toolbar <> 0,'Group icon toolbar');
  if DialogAction = 9 then
  begin
    CheckPreviewPicking(Window,Toolbar);
    PostMessage(Window,WM_CLOSE,0,0);
    Exit;
  end;
  Group := ggBridge;
  if DialogAction = 3 then Group := ggHinge;
  if DialogAction in [4,5] then Group := ggKind;
  if DialogAction >= 6 then Group := ggTemple;
  if DialogAction in [10..15] then Group := ggColor;
  if DialogAction = 16 then Group := ggKind;
  Icon := VisibleChild(Toolbar,'TToolbarIconItem',GroupNames[Group]);
  Check(Icon <> 0,'Group toolbar icon');
  SendMessage(Icon,WM_LBUTTONDOWN,MK_LBUTTON,MakeLParam(10,10));
  SendMessage(Icon,WM_LBUTTONUP,0,MakeLParam(10,10));
  Check(VisibleChild(Window,'TDarkEdit','') = 0,'Page must not contain direct numeric entry');
  if Group = ggColor then
  begin
    OperateLensPreset(Window);
    Exit;
  end;
  if DialogAction = 16 then
  begin
    Slider := TrackbarFor(Window,gtBodyScale);
    Check((Slider <> 0) and (SendMessage(Slider,TBM_GETPOS,0,0) = 1000),'Missing body scale must default to 100%');
    PreviewBeforeEdit := PreviewHash(Window);
    SendMessage(Slider,TBM_SETPOS,1,1150);
    SendMessage(GetParent(Slider),WM_HSCROLL,SB_THUMBPOSITION,Slider);
    SetFocus(Slider);
    SendMessage(Slider,WM_KEYDOWN,VK_RIGHT,1);
    SendMessage(Slider,WM_KEYUP,VK_RIGHT,0);
    Check(SendMessage(Slider,TBM_GETPOS,0,0) = 1151,'Body scale arrow key did not adjust by 0.1%');
    LiveDeadline := GetTickCount64+1800;
    LiveEditPending := True;
    Exit;
  end;
  if DialogAction >= 4 then
  begin
    FirstOption := DepthOriginNames[gdoHinge];
    if DialogAction >= 6 then FirstOption := TempleDepthNames[tdmNormal];
    OriginBox := ChoiceBox(Window,FirstOption);
    Check(OriginBox <> 0,'Depth selector');
    case DialogAction of
      4: begin ExpectedChoice := Ord(gdoHinge); NewChoice := Ord(gdoEar) end;
      5: begin ExpectedChoice := Ord(gdoEar); NewChoice := -1 end;
      6: begin ExpectedChoice := Ord(tdmNormal); NewChoice := Ord(tdmHideBehind) end;
      7: begin ExpectedChoice := Ord(tdmHideBehind); NewChoice := Ord(tdmReflectBehind) end;
    else
      ExpectedChoice := Ord(tdmReflectBehind);
      NewChoice := -1;
    end;
    Check(SendMessage(OriginBox,CB_GETCURSEL,0,0) = ExpectedChoice,'Saved depth setting');
    if NewChoice >= 0 then
    begin
      if DialogAction <> 4 then SelectChoice(OriginBox,NewChoice);
      if (DialogAction in [6,7]) and (SnapshotPath <> '') then
      begin
        if DialogAction = 6 then DepthPreviewName := 'TempleClip.png'
        else DepthPreviewName := 'TempleReflect.png';
        RedrawWindow(Window,nil,0,RDW_INVALIDATE or RDW_ALLCHILDREN or RDW_UPDATENOW);
        CaptureWindow(Window,TPath.Combine(ExtractFilePath(SnapshotPath),DepthPreviewName));
      end;
    end;
    if DialogAction in [4,5] then
    begin
      RimBox := ChoiceBox(Window,RimNames[grFull]);
      LensBox := ChoiceBox(Window,LensNames[glStandard]);
      Check((RimBox <> 0) and (SendMessage(RimBox,CB_GETCOUNT,0,0) = 4),'Dialog rim selector');
      Check((LensBox <> 0) and (SendMessage(LensBox,CB_GETCOUNT,0,0) = Ord(High(TGlassesLens))+1),'Dialog lens selector');
      GetWindowRect(RimBox,RimBounds);
      GetWindowRect(LensBox,LensBounds);
      Check(RimBounds.Bottom <= LensBounds.Top,'Rim and lens selectors overlap');
      if DialogAction = 4 then
      begin
        Check(SendMessage(RimBox,CB_GETCURSEL,0,0) = Ord(grFull),'Dialog legacy full rim');
        Check(SendMessage(LensBox,CB_GETCURSEL,0,0) = Ord(glRound),'Dialog legacy round lens');
        PreviewBeforeEdit := PreviewHash(Window);
        SelectChoice(RimBox,Ord(grUnder));
        NextLensBox := LensBox;
        LiveDeadline := GetTickCount64+1800;
        LiveEditPending := True;
        Exit;
      end
      else
      begin
        Check(SendMessage(RimBox,CB_GETCURSEL,0,0) = Ord(grUnder),'Dialog did not retain rim');
        Check(SendMessage(LensBox,CB_GETCURSEL,0,0) = Ord(glFox),'Dialog did not retain the fox lens');
        SelectChoice(RimBox,Ord(grFull));
        SelectChoice(LensBox,Ord(glStandard));
      end;
    end;
    PostMessage(Window,WM_CLOSE,0,0);
    Exit;
  end;
  Track := gtBridgeWidth;
  case DialogAction of
    1: NewValue := 34.5;
    2: NewValue := 23.2;
  else
    Track := gtFold;
    NewValue := 90;
  end;
  Slider := TrackbarFor(Window,Track);
  Check(Slider <> 0,'Trackbar for the requested setting');
  ParentPage := GetParent(Slider);
  if DialogAction = 2 then
  begin
    PreviewBeforeEdit := PreviewHash(Window);
    SendMessage(Slider,TBM_SETPOS,1,240);
    SendMessage(ParentPage,WM_HSCROLL,SB_THUMBPOSITION,Slider);
  end;
  SendMessage(Slider,TBM_SETPOS,1,Round(NewValue/Tracks[Track].Step));
  SendMessage(ParentPage,WM_HSCROLL,SB_THUMBPOSITION,Slider);

  if DialogAction = 2 then
  begin
    LiveEditPending := True;
    LiveDeadline := GetTickCount64+1800;
    Exit;
  end;

  if SnapshotPath <> '' then
  begin
    RedrawWindow(Window,nil,0,RDW_INVALIDATE or RDW_ALLCHILDREN or RDW_UPDATENOW);
    if DialogAction = 1 then CaptureWindow(Window,SnapshotPath)
    else CaptureWindow(Window,TPath.Combine(ExtractFilePath(SnapshotPath),'HingePage.png'));
  end;
  if DialogAction = 1 then
  begin
    CloseButton := VisibleChild(Window,'TDarkButton','閉じる');
    SendMessage(CloseButton,WM_LBUTTONDOWN,MK_LBUTTON,MakeLParam(8,8));
    SendMessage(CloseButton,WM_LBUTTONUP,0,MakeLParam(8,8));
  end
  else
    PostMessage(Window,WM_CLOSE,0,0);
end;

function FindDialog(Window: HWND; TimerID: LPARAM): BOOL; stdcall;
var
  Slider: HWND;
begin
  Result := True;
  if not IsWindowVisible(Window) or (WindowText(Window) <> '眼鏡の設定') then Exit;
  try
    if LiveEditPending then
    begin
      if UIError <> '' then raise Exception.Create(UIError);
      if PreviewHash(Window) = PreviewBeforeEdit then
      begin
        Check(GetTickCount64 < LiveDeadline,'Editing a setting never changed the preview pixels');
        Exit(False);
      end;
      if DialogAction = 4 then
      begin
        Check(not SettingsText.ContainsKey(RimName) and not SettingsText.ContainsKey(LensName),
          'Draft selectors were saved before closing');
        if NextLensBox <> 0 then
        begin
          PreviewBeforeEdit := PreviewHash(Window);
          SelectChoice(NextLensBox,Ord(glFox));
          NextLensBox := 0;
          LiveDeadline := GetTickCount64+1800;
          Exit(False);
        end;
        SelectChoice(ChoiceBox(Window,DepthOriginNames[gdoHinge]),Ord(gdoEar));
      end
      else if DialogAction = 10 then
      begin
        Check(SettingsText[Tracks[gtTransparency].Name] = '96','Lens preset was saved before closing');
        Slider := TrackbarFor(Window,gtTransparency);
        SendMessage(Slider,TBM_SETPOS,1,47);
        SendMessage(GetParent(Slider),WM_HSCROLL,SB_THUMBPOSITION,Slider);
      end
      else if DialogAction = 13 then
        Check(not SettingsText.ContainsKey(LensOpacityName),'Gradient mode was saved before closing')
      else if DialogAction = 14 then
        Check(SettingsText[Materials[gmLens].Name] = PresetColors[13],'Gradient color was saved before closing')
      else if DialogAction = 16 then
        Check(not SettingsText.ContainsKey(Tracks[gtBodyScale].Name),'Body scale was saved before closing')
      else
      begin
        Check(SettingsText[Tracks[gtBridgeWidth].Name] = '34.5','Draft was saved before closing');
        RedrawWindow(Window,nil,0,RDW_INVALIDATE or RDW_ALLCHILDREN or RDW_UPDATENOW);
        CaptureWindow(Window,TPath.Combine(ExtractFilePath(SnapshotPath),'LivePreview.png'));
      end;
      LiveEditPending := False;
      PostMessage(Window,WM_CLOSE,0,0);
    end
    else
      OperateDialog(Window);
    if not LiveEditPending then
    begin
      KillTimer(0,UINT_PTR(TimerID));
      UIActionDone := True;
    end;
  except
    on E: Exception do
    begin
      KillTimer(0,UINT_PTR(TimerID));
      LiveEditPending := False;
      UIError := E.Message+' (address '+IntToHex(NativeUInt(ExceptAddr),12)+'; EXE '+IntToHex(NativeUInt(HInstance),12)+')';
      PostMessage(Window,WM_CLOSE,0,0);
    end;
  end;
  Result := False;
end;

procedure UITick(Window: HWND; Message: UINT; TimerID: UINT_PTR; Time: DWORD); stdcall;
begin
  EnumThreadWindows(GetCurrentThreadId,@FindDialog,TimerID);
end;

procedure CheckDialog;
var
  Button: PFILTER_ITEM_BUTTON;
  Track: TGlassesTrack;
  Material: TGlassesMaterial;
  Timer: UINT_PTR;
  Action, Before: Integer;
  Value: UTF8String;
begin
  Button := FindItem('眼鏡の設定…');
  Check(Assigned(Button^.Callback2),'Object-specific settings callback');
  PrepareMockFramebuffer;
  Output.Alpha := 1;
  Output.SX := 0.65;
  Output.SY := 0.65;
  Output.SZ := 0.65;
  Output.Y := -16;
  PFILTER_ITEM_TRACK(FindItem(Tracks[gtLensHeight].Name))^.Value := 42;
  PFILTER_ITEM_TRACK(FindItem(Tracks[gtTransparency].Name))^.Value := Tracks[gtTransparency].Initial;
  SettingsText := TDictionary<string,UTF8String>.Create;
  try
    SettingsText.Add('種類','通常のフルリム');
    SettingsText.Add(DepthOriginName,UTF8String(DepthOriginNames[gdoHinge]));
    SettingsText.Add(TempleDepthName,UTF8String(TempleDepthNames[tdmNormal]));
    SettingsText.Add(PadName,UTF8String(PadNames[psIndependent]));
    for Track := Low(TGlassesTrack) to gtTransparency do
      SettingsText.Add(Tracks[Track].Name,UTF8String(FloatToStr(Tracks[Track].Initial,TFormatSettings.Invariant)));
    SettingsText[Tracks[gtLensHeight].Name] := '26,46,直線移動,0';
    for Material := Low(TGlassesMaterial) to High(TGlassesMaterial) do
      SettingsText.Add(Materials[Material].Name,UTF8String(IntToHex(Materials[Material].Color,6)));
    for Action := 1 to 17 do
    begin
      DialogAction := Action;
      Inc(HostInfo.Frame);
      Obj.OriginFrame := HostInfo.Frame;
      CameraMode := Ord(Action = 7);
      if Action = 4 then
      begin
        SettingsText['種類'] := '丸眼鏡';
        PFILTER_ITEM_SELECT(FindItem('種類'))^.Value := 1;
      end;
      if Action = 9 then Output.RY := 0;
      if Action = 13 then SettingsText[Tracks[gtTransparency].Name] := '20,80,直線移動,0';
      if Action = 15 then SettingsText[Tracks[gtTransparencyBottom].Name] := '94,81,直線移動,0';
      Before := BackgroundReads;
      Scene.Flag := SCENE_FLAG_REFERENCE_FRAME;
      DrawFrame;
      Scene.Flag := 0;
      Check(BackgroundReads = Before,'A reference frame was captured');
      if Action = 17 then Framebuffer := nil;
      DrawFrame;
      if Action < 17 then
        Check((BackgroundReads = Before+1) and (RenderedReads = BackgroundReads),'Missing background or drawn frame');
      if Action = 6 then SettingsText[DepthOriginName] := UTF8String(DepthOriginNames[gdoHinge]);
      UIActionDone := False;
      UIError := '';
      Timer := SetTimer(0,0,180,@UITick);
      Check(Timer <> 0,'Dialog timer');
      try
        Button^.Callback2(@HostEdit,@Obj,'眼鏡@SYNC_Glasses',Button^.Name);
      finally
        KillTimer(0,Timer);
      end;
      Check(UIActionDone,'Modal dialog: '+UIError);
      Value := SettingsText[Tracks[gtBridgeWidth].Name];
      if Action = 1 then Check(Value = '34.5','Close button did not save the width')
      else Check(Value = '23.2','Window close did not save the width');
      Check(Writes = 1+Ord(Action >= 2)+Ord(Action >= 3)+3*Ord(Action >= 4)+
        2*Ord(Action >= 5)+Ord(Action >= 6)+Ord(Action >= 7)+2*EnsureRange(Action-9,0,3)+4*Ord(Action >= 13)+
        3*Ord(Action >= 14)+Ord(Action >= 16),
        'Unexpected writes to the host');
      if Action = 4 then
      begin
        Check(SettingsText[RimName] = UTF8String(RimNames[grUnder]),'Rim selection was not written to the host');
        Check(SettingsText[LensName] = UTF8String(LensNames[glFox]),'Fox lens selection was not written to the host');
        Check(SettingsText['種類'] = '丸眼鏡','Dialog overwrote the legacy kind');
      end;
      if Action in [4,5] then
        Check(SettingsText[DepthOriginName] = UTF8String(DepthOriginNames[gdoEar]),
          'Depth origin selection was not written to the host');
      if Action >= 7 then
        Check(SettingsText[TempleDepthName] = UTF8String(TempleDepthNames[tdmReflectBehind]),
          'Temple depth selection was not written to the host');
      Check(SettingsText[Tracks[gtLensHeight].Name] = '26,46,直線移動,0','Modified an animated track');
      if Action >= 16 then
        Check(SettingsText[Tracks[gtBodyScale].Name] = '115.1','Fractional body scale was not saved');
      if Action in [10..14] then
        Check(SettingsText[Materials[gmLens].Name] = PresetColors[Action],'Lens preset color was not saved');
      if Action in [10..12] then
        Check(SettingsText[Tracks[gtTransparency].Name] = SavedTransparency[Action],
          'Lens preset transparency or manual adjustment was not saved');
      if Action >= 13 then
      begin
        Check(SettingsText[Tracks[gtTransparency].Name] = '20,80,直線移動,0','Animated transparency changed');
        Check(SettingsText[LensOpacityName] = UTF8String(LensOpacityNames[lomGradient]),'Gradient mode was not saved');
        case Action of
          13: Check((SettingsText[Tracks[gtTransparencyTop].Name] = '18') and
            (SettingsText[Tracks[gtTransparencyBottom].Name] = '88'),'Customized gradient endpoints were not saved');
          14: Check((SettingsText[Tracks[gtTransparencyTop].Name] = '60') and
            (SettingsText[Tracks[gtTransparencyBottom].Name] = '94'),'Amber gradient endpoints were not saved');
          15: Check(SettingsText[Tracks[gtTransparencyBottom].Name] = '94,81,直線移動,0','Animated gradient was overwritten');
        end;
      end;
    end;
  finally
    SettingsText.Free;
    Framebuffer := nil;
  end;
  Writeln('Single AUF2 editor: paired background and frame, live slider pixels, animated settings preserved, close-to-save.');
  Writeln('Preview selection: bridge and lens pages, selection outline, empty click, pan and wheel zoom.');
  Writeln('Lens presets: live preview, custom transparency after applying, and animated settings preserved.');
end;

procedure CheckPlugin(const Filename: string; TestUI: Boolean);
var
  Module: HMODULE;
  Initialize: TInitialize;
  Required: TRequired;
  GetTable: TGetTable;
  Uninitialize: TUninitialize;
  V: PVertex;
  RimItem, LensItem, LegacyKindItem, OriginItem, TempleDepthItem: PFILTER_ITEM_SELECT;
  BodyScaleItem: PFILTER_ITEM_TRACK;
  Rim: TGlassesRim;
  Lens: TGlassesLens;
  LensDefault: Integer;
  LegacyRoundMesh: string;
  Count, J, Translucent: Integer;
  HingeMesh, EarMesh: string;
  LensMeshes: array[TGlassesLens] of string;
  PreviousLens: TGlassesLens;
  Camera: Boolean;
begin
  Module := LoadLibrary(PWideChar(Filename));
  if Module = 0 then RaiseLastOSError;
  Captured := TMemoryStream.Create;
  try
    Initialize := GetProcAddress(Module,'InitializePlugin');
    Required := GetProcAddress(Module,'RequiredVersion');
    GetTable := GetProcAddress(Module,'GetFilterPluginTable');
    Uninitialize := GetProcAddress(Module,'UninitializePlugin');
    Check(Assigned(Initialize) and Assigned(Required) and Assigned(GetTable) and
      Assigned(Uninitialize),'Missing AUF2 DLL exports');
    Check((Required() = 2011600) and (Initialize(2011500) = 0) and
      (Initialize(2011600) = 1),'Version gate');
    Table := GetTable();
    Check((Table <> nil) and (string(Table^.Name) = '眼鏡') and (string(Table^.Label_) = 'SYNC') and
      (Table^.Flag = FILTER_FLAG_VIDEO or FILTER_FLAG_INPUT or FILTER_FLAG_USERDATA),'Object registration');
    Check(Table^.Items[1] = FindItem(TempleDepthName),'Temple depth needs to be a top-level host selector');
    BodyScaleItem := FindItem(Tracks[gtBodyScale].Name);
    Check((Table^.Items[2] = Pointer(BodyScaleItem)) and (BodyScaleItem^.Value = 100) and
      (BodyScaleItem^.S = 1) and (BodyScaleItem^.E = 400) and (Abs(BodyScaleItem^.Step-0.1) < 1E-6),
      'AviUtl2 body scale metadata');
    Video.Object_ := @Obj;
    Video.UserData := Table^.Func_Create(1);
    Check(Video.UserData <> nil,'Session create');
    try
      Video.SetImageData := SetImage;
      Video.SetDefaultAnchor := SetAnchor;
      Video.SetCullingState := SetCulling;
      Video.GetOutputImageParam := GetOutput;
      Video.DrawPoly := DrawPoly;
      Video.GetCameraMode := GetCamera;
      Output.SX := 1;
      Output.SY := 1;
      Output.SZ := 1;
      Output.Alpha := 1;
      Output.RY := -33;
      LegacyKindItem := FindItem('種類');
      Check((string(LegacyKindItem^.List[0].Name) = '通常のフルリム') and
        (string(LegacyKindItem^.List[1].Name) = '丸眼鏡'),'Legacy project names');
      RimItem := FindItem(RimName);
      Check(RimItem^.Value = Ord(grFull),'Full rim default');
      for Rim := Low(TGlassesRim) to High(TGlassesRim) do
        Check((string(RimItem^.List[Ord(Rim)].Name) = string(RimNames[Rim])) and
          (RimItem^.List[Ord(Rim)].Value = Ord(Rim)), 'Host rim choice');
      Check(RimItem^.List[Ord(High(TGlassesRim))+1].Name = nil,'Rim list terminator');
      LensItem := FindItem(LensName);
      LensDefault := LensItem^.Value;
      Check(LensItem^.List[0].Value = LensDefault,'Lens default must defer to the saved legacy shape');
      for Lens := Low(TGlassesLens) to High(TGlassesLens) do
        Check((string(LensItem^.List[Ord(Lens)+1].Name) = string(LensNames[Lens])) and
          (LensItem^.List[Ord(Lens)+1].Value = Ord(Lens)), 'Host lens choice');
      Check(LensItem^.List[Ord(High(TGlassesLens))+2].Name = nil,'Lens list terminator');
      OriginItem := FindItem(DepthOriginName);
      Check(OriginItem^.Value = Ord(gdoHinge),'AUF2 default origin must be the hinge');
      DrawFrame;
      Check((CameraCalls = 0) and (DrawCalls > 0) and (Captured.Size > 0),'2.1.16 standard path');
      CheckSorted(Vec(-Sin(DegToRad(Output.RY)),0,Cos(DegToRad(Output.RY))));
      Captured.Position := 0;
      HingeMesh := THashSHA2.GetHashString(Captured);
      Count := Captured.Size div SizeOf(TVertexColorNorm);
      BodyScaleItem^.Value := 100.1;
      DrawFrame;
      Captured.Position := 0;
      Check((Captured.Size = Count*SizeOf(TVertexColorNorm)) and
        (THashSHA2.GetHashString(Captured) <> HingeMesh),'Fractional body scale did not update the rendered mesh');
      BodyScaleItem^.Value := 100;
      OriginItem^.Value := Ord(gdoEar);
      DrawFrame;
      Check(Captured.Size = Count*SizeOf(TVertexColorNorm),'Ear-origin mesh changed vertex count');
      Captured.Position := 0;
      EarMesh := THashSHA2.GetHashString(Captured);
      Check(EarMesh <> HingeMesh,'Renderer did not invalidate the mesh when the origin changed');
      OriginItem^.Value := Ord(gdoHinge);
      DrawFrame;
      Captured.Position := 0;
      Check(THashSHA2.GetHashString(Captured) = HingeMesh,'Hinge origin did not restore the mesh');
      Writeln('Standard three-quarter hinge mesh SHA256: ',HingeMesh);
      Writeln('Standard three-quarter ear mesh SHA256: ',EarMesh);
      LegacyKindItem^.Value := LegacyKindItem^.List[1].Value;
      DrawFrame;
      Check(Captured.Size = Count*SizeOf(TVertexColorNorm),'Round frames lost geometry');
      Captured.Position := 0;
      LegacyRoundMesh := THashSHA2.GetHashString(Captured);
      Check(LegacyRoundMesh <> HingeMesh,'Missing new selector did not retain the legacy round shape');
      LensItem^.Value := Ord(glStandard);
      DrawFrame;
      Captured.Position := 0;
      Check(THashSHA2.GetHashString(Captured) = HingeMesh,'Standard did not override the legacy round shape');
      LegacyKindItem^.Value := LegacyKindItem^.List[0].Value;
      LensItem^.Value := Ord(glRound);
      DrawFrame;
      Captured.Position := 0;
      Check(THashSHA2.GetHashString(Captured) = LegacyRoundMesh,'Explicit round and legacy round rendered differently');
      Writeln('Legacy round three-quarter hinge mesh SHA256: ',LegacyRoundMesh);
      LensMeshes[glStandard] := HingeMesh;
      LensMeshes[glRound] := LegacyRoundMesh;
      for Lens := glFox to glHexagon do
      begin
        LensItem^.Value := Ord(Lens);
        DrawFrame;
        Captured.Position := 0;
        LensMeshes[Lens] := THashSHA2.GetHashString(Captured);
        for PreviousLens := Low(TGlassesLens) to Pred(Lens) do
          Check(LensMeshes[Lens] <> LensMeshes[PreviousLens],'Lens selector did not produce a distinct shape');
      end;
      RimItem^.Value := Ord(grHalf);
      DrawFrame;
      Check(Captured.Size < Count*SizeOf(TVertexColorNorm),'Rim selector did not rebuild the cached mesh');
      RimItem^.Value := Ord(grFull);
      LensItem^.Value := LensDefault;
      Writeln('AUF2: independent selectors and legacy project fallback.');

      Check(Initialize(2011700) = 1,'2.1.17 version gate');
      for Camera := False to True do
      begin
        CameraMode := Ord(Camera);
        DrawFrame;
        Check((CameraCalls = 1) and (Captured.Size = Count*SizeOf(TVertexColorNorm)),'Camera dispatch');
        V := Captured.Memory;
        Translucent := 0;
        for J := 0 to Count-1 do
          if V[J].A < 1 then
          begin
            Inc(Translucent);
            Check(Abs(V[J].A-0.04)<0.001,'Default lens alpha');
          end
          else if Camera then Check(Translucent = 0,'Transparent geometry was sent before opaque');
        Check(Translucent > 0,'Default lens vertices');
      end;

      TempleDepthItem := FindItem(TempleDepthName);
      Check(TempleDepthItem^.Value = Ord(tdmNormal),'Default temple depth must be normal');
      TempleDepthItem^.Value := Ord(tdmHideBehind);
      DrawFrame;
      Check((Captured.Size > 0) and (Captured.Size < Count*SizeOf(TVertexColorNorm)),
        'Camera path did not remove rear temple faces');
      TempleDepthItem^.Value := Ord(tdmReflectBehind);
      DrawFrame;
      Check(Captured.Size > Count*SizeOf(TVertexColorNorm),'Camera path did not split and reflect rear faces');
      TempleDepthItem^.Value := Ord(tdmNormal);

      PFILTER_ITEM_TRACK(FindItem(Tracks[gtTransparency].Name))^.Value := 100;
      DrawFrame;
      Check(Captured.Size = (Count-Translucent)*SizeOf(TVertexColorNorm),'Invisible lens must be skipped');
      CancelSubmission := True;
      DrawFrame;
      Check(DrawCalls = 1,'Early DrawPoly failure');
      CancelSubmission := False;
      Output.Alpha := 0;
      DrawFrame;
      Check(DrawCalls = 0,'Invisible object submitted triangles');
      if TestUI then CheckDialog;
    finally
      Table^.Func_Destroy(1,Video.UserData);
      Uninitialize;
    end;
    Writeln('AUF2: registration, alpha, sorting, camera modes, draw abort.');
  finally
    Captured.Free;
    FreeLibrary(Module);
  end;
end;

begin
  try
    Check(ParamCount >= 1,'Usage: Glasses_RenderTests <auf2> [preview.png]');
    if ParamCount > 1 then SnapshotPath := ExpandFileName(ParamStr(2));
    CheckGlassesModels;
    CheckPlugin(ExpandFileName(ParamStr(1)),ParamCount > 1);
  except
    on E: Exception do
    begin
      Writeln(ErrOutput,E.ClassName,': ',E.Message,' (RVA ',IntToHex(NativeUInt(ExceptAddr)-NativeUInt(HInstance),8),')');
      Halt(1);
    end;
  end;
end.
