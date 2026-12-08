unit Glasses_Dialog;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// 部位ごとの設定ドラフトを操作し、現在の形状をその場で確認するモーダル画面。

interface

uses Winapi.Windows, Winapi.Messages, System.Classes, System.Types, System.UITypes,
  Vcl.Forms, Vcl.Controls, Vcl.ExtCtrls, Vcl.ComCtrls, Vcl.StdCtrls, Glasses_Settings, Glasses_Preview, Glasses_ReferenceFrame,
  HorizontalTrackBarControl, DarkButton, DarkComboBox, DarkThemeDpiContext, ToolbarButtons;

type
  TGlassesDialog = class(TForm)
  private
    FOwnerWindow: HWND;              // ホスト所有。設定コールバック中の親ウィンドウ。
    FDpiContext: TDarkThemeDpiContext;
    FLayoutDpi: Integer;             // 96 DPIの設計寸法を換算する現在値。
    FApplyingDpi: Boolean;
    FSettings: TGlassesSettings;    // 閉じるまで編集する設定値の控え。
    FReadOnly: TGlassesTrackSet;
    FOnSettingsChange: TNotifyEvent;
    FPageToolbar: TToolbarButtons;
    FSettingsPane: TPanel;
    FPageControl: TPageControl;
    FPages: array[TGlassesGroup] of TScrollBox;
    FSliders: array[TGlassesTrack] of TDarkHorizontalTrackBar;
    FTrackCaptions, FTrackValues: array[TGlassesTrack] of TLabel;
    FSwatches: array[TGlassesMaterial] of TShape;
    FRim, FLens, FPads, FDepthOrigin, FTempleDepth, FLensOpacity: TComboBox;
    FPreview: TGlassesPreview;
    function Px(Value: Integer): Integer;
    procedure DesignBounds(Control: TControl; X,Y,W,H: Integer);
    procedure FitWindow(ReferenceWindow: HWND; Center: Boolean);
    procedure UpdateToolbarSize;
    procedure UpdateLayout;
    procedure RefreshDpiMetrics(ADpi: Integer);
    function CreatePane(Parent: TWinControl; Alignment: TAlign): TPanel;
    function CreateCaption(Parent: TWinControl; const Text: string; X,Y: Integer): TLabel;
    function CreateChoiceBox(Parent: TWinControl; Name: PWideChar; Y: Integer): TComboBox;
    procedure AddFooterText(Footer: TPanel; RightEdge, Y: Integer; const Text: string);
    procedure BuildControls;
    procedure AddLensPresets(Parent: TWinControl; var Y: Integer);
    procedure AddLensOpacityControls(Parent: TWinControl; var Y: Integer);
    procedure UpdateLensOpacityControls;
    procedure AddTrackEditor(Track: TGlassesTrack; Y: Integer);
    procedure ShowTrackValue(Track: TGlassesTrack);
    procedure SelectGroup(Sender: TObject; ATag: Integer);
    procedure PreviewGroupSelected(Sender: TObject; Group: TGlassesGroup);
    procedure ToolbarKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure CMDialogKey(var Message: TCMDialogKey); message CM_DIALOGKEY;
    procedure SelectType(Sender: TObject);
    procedure SettingsChanged;
    procedure CloseEditor(Sender: TObject);
    procedure UpdatePadControls;
    procedure ChangeSlider(Sender: TObject);
    procedure ChangeColor(Sender: TObject);
    procedure ApplyLensPreset(Sender: TObject);
    procedure ChangeLensOpacity(Sender: TObject);
  protected
    procedure CreateParams(var Params: TCreateParams); override;
    procedure CreateWnd; override;
    procedure Resize; override;
    procedure DoBeforeMonitorDpiChanged(OldDPI, NewDPI: Integer); override;
    procedure DoAfterMonitorDpiChanged(OldDPI, NewDPI: Integer); override;
  public
    procedure MouseWheelHandler(var Message: TMessage); override;
    // 呼び出し元が渡したウィンドウのDPIで初期レイアウトを構築する。
    constructor CreateEditor(OwnerWindow: HWND; ADpi: Integer; const Settings: TGlassesSettings;
      ReadOnly: TGlassesTrackSet; const Frame: TGlassesReferenceFrame);
    // 採取済みフレームを表示用ビットマップへコピーする。
    procedure UpdateReference(const Frame: TGlassesReferenceFrame);
    // 採取済みの表示と、編集中のメッシュを合成した表示を切り替える。
    procedure UpdateScene(const Scene: TGlassesPreviewScene; const Settings: TGlassesSettings;
      RenderDraft: Boolean);
    property LayoutDpi: Integer read FLayoutDpi;
    // 閉じた画面からホストに渡す、編集中の設定値の控え。
    property Settings: TGlassesSettings read FSettings;
    // 専用画面で変更が発生したとき、ホストにプレビュー更新を依頼する。
    property OnSettingsChange: TNotifyEvent read FOnSettingsChange write FOnSettingsChange;
  end;

implementation

uses System.SysUtils, System.Math, Vcl.Graphics, Vcl.ImgList, Winapi.Dwmapi, Winapi.UxTheme,
  ColorPickerDialog, DarkThemeColors, DarkThemeMetrics, ToolbarIcon, Glasses_PageIcons;

const
  RowHeight = 43;
  FirstRow = 61;
  FieldLeft = 14;
  FieldRight = 270;
  ToolbarButtonSize = 42;
  DesignMinWidth = 850;
  DesignMinHeight = 545;
  ShellColor = TColor($00252321);
  RailColor = TColor($002C2927);
  SheetColor = TColor($00262626);
  LineColor = TColor($00443E39);
  SelectedColor = TColor($00423A32);
  MutedText = TColor($00BFB8B1);

type
  TToolbarIconKeyAccess = class(TToolbarIconItem);
  TLensPreset = (lpClear, lpSmoke, lpAmber, lpGradientSmoke, lpGradientAmber);

const
  LensPresetNames: array[TLensPreset] of PWideChar =
    ('クリア','スモーク','アンバー','スモーク（グラデ）','アンバー（グラデ）');
  LensPresetModes: array[TLensPreset] of TLensOpacityMode =
    (lomUniform,lomUniform,lomUniform,lomGradient,lomGradient);
  LensPresetTracks: array[TLensOpacityMode] of TGlassesTrackSet =
    ([gtTransparency],[gtTransparencyTop,gtTransparencyBottom]);

function ColorToVcl(Color: Cardinal): TColor;
begin
  Result := RGB((Color shr 16) and 255,(Color shr 8) and 255,Color and 255);
end;

constructor TGlassesDialog.CreateEditor(OwnerWindow: HWND; ADpi: Integer;
  const Settings: TGlassesSettings; ReadOnly: TGlassesTrackSet; const Frame: TGlassesReferenceFrame);
begin
  inherited CreateNew(nil);
  FOwnerWindow := OwnerWindow;
  FLayoutDpi := NormalizeDarkThemeDpi(ADpi);
  FDpiContext := TDarkThemeDpiContext.Create(Self);
  FDpiContext.Dpi := FLayoutDpi;
  Scaled := True;
  ScaleForPPI(FLayoutDpi);
  FSettings := Settings;
  FReadOnly := ReadOnly;
  Caption := '眼鏡の設定';
  Position := poDesigned;
  BorderStyle := bsSizeable;
  AutoScroll := False;
  BorderIcons := [biSystemMenu];
  ClientWidth := Px(1110);
  ClientHeight := Px(546);
  Font.Name := 'Yu Gothic UI';
  Font.PixelsPerInch := FLayoutDpi;
  Font.Size := 10;
  Font.Color := DarkThemePanelText;
  Color := ShellColor;
  FitWindow(FOwnerWindow,True);
  BuildControls;
  UpdateLayout;
  UpdateReference(Frame);
end;

function TGlassesDialog.Px(Value: Integer): Integer;
begin
  Result := FDpiContext.Scale(Value);
end;

procedure TGlassesDialog.DesignBounds(Control: TControl; X,Y,W,H: Integer);
begin
  Control.SetBounds(Px(X),Px(Y),Px(X+W)-Px(X),Px(Y+H)-Px(Y));
end;

procedure TGlassesDialog.FitWindow(ReferenceWindow: HWND; Center: Boolean);
var
  Display: TMonitor;
  Work, Anchor: TRect;
  MaxW, MaxH, W, H, X, Y: Integer;
begin
  Display := Screen.MonitorFromWindow(ReferenceWindow,mdNearest);
  if Display = nil then Display := Screen.PrimaryMonitor;
  if Display = nil then
  begin
    Constraints.MinWidth := Px(DesignMinWidth);
    Constraints.MinHeight := Px(DesignMinHeight);
    Exit;
  end;
  Work := Display.WorkareaRect;
  InflateRect(Work,-Px(8),-Px(8));
  MaxW := Max(1,Work.Width);
  MaxH := Max(1,Work.Height);
  Constraints.MinWidth := Min(Px(DesignMinWidth),MaxW);
  Constraints.MinHeight := Min(Px(DesignMinHeight),MaxH);
  W := Min(Width,MaxW);
  H := Min(Height,MaxH);
  X := Left;
  Y := Top;
  if Center then
  begin
    if (ReferenceWindow = 0) or not GetWindowRect(ReferenceWindow,Anchor) then Anchor := Work;
    X := Anchor.Left+(Anchor.Width-W) div 2;
    Y := Anchor.Top+(Anchor.Height-H) div 2;
  end;
  SetBounds(EnsureRange(X,Work.Left,Work.Right-W),EnsureRange(Y,Work.Top,Work.Bottom-H),W,H);
end;

procedure TGlassesDialog.UpdateToolbarSize;
var
  ButtonSize: Integer;
  Group: TGlassesGroup;
begin
  if not Assigned(FPageToolbar) or
    (FPageToolbar.Items.Count <> Ord(High(TGlassesGroup))+1) then Exit;
  ButtonSize := Max(1,Min(Px(ToolbarButtonSize),
    (FPageToolbar.Parent.ClientWidth-2*Px(12)) div FPageToolbar.Items.Count));
  if (FPageToolbar.Images.Width = ButtonSize) and
    (FPageToolbar.Items[0].Width = ButtonSize) and (FPageToolbar.Items[0].Height = ButtonSize) then Exit;
  BuildGlassesPageIcons(FPageToolbar.Images,ButtonSize);
  FPageToolbar.SetBounds(Px(12),Px(6),ButtonSize*FPageToolbar.Items.Count,ButtonSize);
  for Group := Low(TGlassesGroup) to High(TGlassesGroup) do
    FPageToolbar.Items[Ord(Group)].SetIcon(Ord(Group),ButtonSize,ButtonSize);
  FPageToolbar.Relayout;
end;

procedure TGlassesDialog.UpdateLayout;
begin
  if Assigned(FSettingsPane) then
    FSettingsPane.Width := Min(Px(296),Max(1,(ClientWidth-3*Px(12))*2 div 3));
  UpdateToolbarSize;
end;

procedure TGlassesDialog.RefreshDpiMetrics(ADpi: Integer);
var
  I: Integer;
begin
  FLayoutDpi := NormalizeDarkThemeDpi(ADpi);
  FDpiContext.Dpi := FLayoutDpi;
  // 共通コントロールの寸法をVCLの拡縮が完了した時点で揃える。
  for I := 0 to ComponentCount-1 do
    if Components[I] is TDarkComboBox then
      TDarkComboBox(Components[I]).ApplyDpi
    else if Components[I] is TDarkButton then
      TDarkButton(Components[I]).ApplyDpi;
end;

procedure TGlassesDialog.Resize;
begin
  inherited;
  if not FApplyingDpi and not (csDestroying in ComponentState) then UpdateLayout;
end;

procedure TGlassesDialog.DoBeforeMonitorDpiChanged(OldDPI, NewDPI: Integer);
begin
  FApplyingDpi := True;
  inherited;
end;

procedure TGlassesDialog.DoAfterMonitorDpiChanged(OldDPI, NewDPI: Integer);
begin
  // WM_DPICHANGEDではVCLがすでに寸法を更新している。
  try
    RefreshDpiMetrics(NewDPI);
    FitWindow(Handle,False);
  finally
    FApplyingDpi := False;
  end;
  UpdateLayout;
  inherited;
end;

procedure TGlassesDialog.UpdateReference(const Frame: TGlassesReferenceFrame);
begin
  FPreview.SetReference(Frame);
end;

procedure TGlassesDialog.UpdateScene(const Scene: TGlassesPreviewScene; const Settings: TGlassesSettings;
  RenderDraft: Boolean);
begin
  FPreview.SetScene(Scene,Settings,RenderDraft);
end;

procedure TGlassesDialog.CreateParams(var Params: TCreateParams);
begin
  inherited;
  if FOwnerWindow <> 0 then Params.WndParent := FOwnerWindow;
end;

procedure ApplyDarkCaption(Window: HWND);
const
  DWMWA_USE_IMMERSIVE_DARK_MODE = 20;
var
  UseDark: BOOL;
begin
  UseDark := True;
  DwmSetWindowAttribute(Window,DWMWA_USE_IMMERSIVE_DARK_MODE,@UseDark,SizeOf(UseDark));
end;

procedure TGlassesDialog.CreateWnd;
begin
  inherited;
  ApplyDarkCaption(Handle);
end;

procedure TGlassesDialog.MouseWheelHandler(var Message: TMessage);
var
  Mouse: TCMMouseWheel absolute Message;
begin
  if Assigned(FPreview) and PtInRect(FPreview.ClientRect,
    FPreview.ScreenToClient(Point(Mouse.XPos,Mouse.YPos))) then
  begin
    Message.Result := FPreview.Perform(CM_MOUSEWHEEL,Message.WParam,Message.LParam);
    if Message.Result <> 0 then Exit;
  end;
  inherited;
end;

function TGlassesDialog.CreatePane(Parent: TWinControl; Alignment: TAlign): TPanel;
begin
  Result := TPanel.Create(Self);
  Result.Parent := Parent;
  Result.BevelOuter := bvNone;
  Result.ParentBackground := False;
  Result.ParentColor := False;
  Result.Color := ShellColor;
  Result.Align := Alignment;
end;

function TGlassesDialog.CreateCaption(Parent: TWinControl; const Text: string; X,Y: Integer): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := Parent;
  Result.Caption := Text;
  Result.Left := Px(X);
  Result.Top := Px(Y);
end;

procedure TGlassesDialog.AddFooterText(Footer: TPanel; RightEdge, Y: Integer; const Text: string);
var
  StatusLabel: TLabel;
begin
  StatusLabel := CreateCaption(Footer,Text,12,Y);
  StatusLabel.AutoSize := False;
  StatusLabel.EllipsisPosition := epEndEllipsis;
  StatusLabel.SetBounds(Px(12),Px(Y),Max(0,RightEdge-Px(24)),Px(18));
  StatusLabel.Anchors := [akLeft,akTop,akRight];
end;

function TGlassesDialog.CreateChoiceBox(Parent: TWinControl; Name: PWideChar; Y: Integer): TComboBox;
begin
  Result := TDarkComboBox.Create(Self);
  Result.Parent := Parent;
  TDarkComboBox(Result).DpiContext := FDpiContext;
  Result.Font.Name := Font.Name;
  DesignBounds(Result,FieldLeft,Y+20,FieldRight-FieldLeft,24);
  CreateCaption(Parent,Name,FieldLeft,Y).FocusControl := Result;
end;

procedure TGlassesDialog.BuildControls;
var
  ToolbarRow, RightPane, PreviewHelp, Footer: TPanel;
  Tab: TTabSheet;
  Images: TImageList;
  Icon: TToolbarIconItem;
  Track: TGlassesTrack;
  Group: TGlassesGroup;
  Material: TGlassesMaterial;
  Rim: TGlassesRim;
  Lens: TGlassesLens;
  DepthOrigin: TGlassesDepthOrigin;
  TempleDepth: TTempleDepthMode;
  Pads: TPadStyle;
  Y, ButtonSize: Integer;
  Button, CloseButton: TDarkButton;
  LabelControl: TLabel;

begin
  Footer := CreatePane(Self,alBottom);
  Footer.Height := Px(50);
  CloseButton := TDarkButton.Create(Self);
  CloseButton.Parent := Footer;
  CloseButton.DpiContext := FDpiContext;
  CloseButton.SetBounds(Footer.ClientWidth-Px(118),Px(9),Px(102),Px(32));
  CloseButton.Anchors := [akTop,akRight];
  CloseButton.Caption := '閉じる';
  CloseButton.Cancel := True;
  CloseButton.OnClick := CloseEditor;

  ButtonSize := Px(ToolbarButtonSize);
  ToolbarRow := CreatePane(Self,alTop);
  ToolbarRow.Height := Px(ToolbarButtonSize+12);
  ToolbarRow.Color := RailColor;
  Images := TImageList.Create(Self);
  BuildGlassesPageIcons(Images,ButtonSize);
  FPageToolbar := TToolbarButtons.Create(Self);
  FPageToolbar.Parent := ToolbarRow;
  FPageToolbar.SetBounds(Px(12),Px(6),ButtonSize*(Ord(High(TGlassesGroup))+1),ButtonSize);
  FPageToolbar.Images := Images;
  FPageToolbar.NormalColor := RailColor;
  FPageToolbar.HoverColor := LineColor;
  FPageToolbar.DownColor := SelectedColor;
  FPageToolbar.OnButtonClick := SelectGroup;
  for Group := Low(TGlassesGroup) to High(TGlassesGroup) do
  begin
    Icon := FPageToolbar.AddIcon(GroupNames[Group],Ord(Group),nil,Ord(Group));
    Icon.Caption := GroupNames[Group];
    Icon.TabStop := True;
    TToolbarIconKeyAccess(Icon).OnKeyDown := ToolbarKeyDown;
  end;

  FSettingsPane := CreatePane(Self,alLeft);
  FSettingsPane.Width := Px(296);
  FSettingsPane.AlignWithMargins := True;
  FSettingsPane.Margins.SetBounds(Px(12),Px(10),0,0);

  FPageControl := TPageControl.Create(Self);
  FPageControl.Parent := FSettingsPane;
  FPageControl.StyleElements := [];
  FPageControl.Align := alClient;
  for Group := Low(TGlassesGroup) to High(TGlassesGroup) do
  begin
    Tab := TTabSheet.Create(Self);
    Tab.Caption := GroupNames[Group];
    Tab.TabVisible := False;
    Tab.PageControl := FPageControl;
    FPages[Group] := TScrollBox.Create(Self);
    FPages[Group].Parent := Tab;
    FPages[Group].Align := alClient;
    FPages[Group].BorderStyle := bsNone;
    FPages[Group].Color := SheetColor;
    FPages[Group].VertScrollBar.Tracking := True;
    LabelControl := CreateCaption(FPages[Group],GroupNames[Group],FieldLeft,13);
    LabelControl.Font.Style := [fsBold];
    LabelControl.Font.Size := 15;
    with TShape.Create(Self) do
    begin
      Parent := FPages[Group];
      SetBounds(Px(FieldLeft),Px(48),Px(FieldRight-FieldLeft),Px(1));
      Brush.Color := LineColor;
      Pen.Style := psClear;
    end;
    Y := FirstRow;
    case Group of
      ggKind:
        begin
          AddTrackEditor(gtBodyScale,Y);
          Inc(Y,RowHeight);
          FRim := CreateChoiceBox(FPages[Group],RimName,Y);
          for Rim := Low(TGlassesRim) to High(TGlassesRim) do FRim.Items.Add(RimNames[Rim]);
          FRim.ItemIndex := Ord(FSettings.Rim);
          FRim.OnChange := SelectType;
          Inc(Y,55);
          FLens := CreateChoiceBox(FPages[Group],LensName,Y);
          for Lens := Low(TGlassesLens) to High(TGlassesLens) do FLens.Items.Add(LensNames[Lens]);
          FLens.ItemIndex := Ord(FSettings.Lens);
          FLens.OnChange := SelectType;
          Inc(Y,55);
          FDepthOrigin := CreateChoiceBox(FPages[Group],DepthOriginName,Y);
          for DepthOrigin := Low(TGlassesDepthOrigin) to High(TGlassesDepthOrigin) do
            FDepthOrigin.Items.Add(DepthOriginNames[DepthOrigin]);
          FDepthOrigin.ItemIndex := Ord(FSettings.DepthOrigin);
          FDepthOrigin.OnChange := SelectType;
          CreateCaption(FPages[Group],'AviUtl2で回転するときの支点の奥行き',FieldLeft,Y+48);
        end;
      ggTemple:
        begin
          FTempleDepth := CreateChoiceBox(FPages[Group],TempleDepthName,Y);
          for TempleDepth := Low(TTempleDepthMode) to High(TTempleDepthMode) do
            FTempleDepth.Items.Add(TempleDepthNames[TempleDepth]);
          FTempleDepth.ItemIndex := Ord(FSettings.TempleDepth);
          FTempleDepth.OnChange := SelectType;
          CreateCaption(FPages[Group],'テンプルとモダンに適用。境界はZ=0。',FieldLeft,Y+48);
          Inc(Y,70);
        end;
      ggPad:
        begin
          FPads := CreateChoiceBox(FPages[Group],PadName,Y);
          for Pads := Low(TPadStyle) to High(TPadStyle) do FPads.Items.Add(PadNames[Pads]);
          FPads.ItemIndex := Ord(FSettings.Pads);
          FPads.OnChange := SelectType;
          Inc(Y,55);
        end;
      ggColor:
        begin
          AddLensPresets(FPages[Group],Y);
          AddLensOpacityControls(FPages[Group],Y);
        end;
    end;
    for Track := Low(TGlassesTrack) to High(TGlassesTrack) do
      if (Tracks[Track].Group = Group) and not (Track in [gtTransparency..gtTransparencyBottom,gtBodyScale]) then
      begin
        AddTrackEditor(Track,Y);
        Inc(Y,RowHeight);
      end;
    if Group = ggColor then
      for Material := Low(TGlassesMaterial) to High(TGlassesMaterial) do
      begin
        FSwatches[Material] := TShape.Create(Self);
        FSwatches[Material].Parent := FPages[Group];
        DesignBounds(FSwatches[Material],156,Y+6,42,19);
        FSwatches[Material].Brush.Color := ColorToVcl(FSettings.Colors[Material]);
        FSwatches[Material].Pen.Color := DarkThemeControlBorder;
        Button := TDarkButton.Create(Self);
        Button.Parent := FPages[Group];
        Button.DpiContext := FDpiContext;
        DesignBounds(Button,206,Y+1,64,32);
        Button.Caption := '変更…';
        Button.Tag := Ord(Material);
        Button.Hint := Materials[Material].Name;
        Button.ShowHint := True;
        Button.OnClick := ChangeColor;
        CreateCaption(FPages[Group],Materials[Material].Name,FieldLeft,Y+5).FocusControl := Button;
        Inc(Y,36);
      end;
  end;

  if FReadOnly = [] then
    AddFooterText(Footer,CloseButton.Left,14,'閉じると変更をAviUtl2へ反映します。')
  else
  begin
    AddFooterText(Footer,CloseButton.Left,6,'閉じると変更をAviUtl2へ反映します。');
    AddFooterText(Footer,CloseButton.Left,25,'移動設定のある項目はAviUtl2の標準設定で編集できます。');
  end;
  SelectGroup(Self,Ord(ggKind));
  ActiveControl := FPageToolbar.Items[Ord(ggKind)];

  RightPane := CreatePane(Self,alClient);
  RightPane.AlignWithMargins := True;
  RightPane.Margins.SetBounds(Px(12),Px(10),Px(12),0);
  PreviewHelp := CreatePane(RightPane,alBottom);
  PreviewHelp.Height := Px(27);
  LabelControl := CreateCaption(PreviewHelp,'クリックで部位選択　ドラッグで移動　ホイールで拡大・縮小',0,5);
  LabelControl.Font.Color := MutedText;
  LabelControl.AutoSize := False;
  LabelControl.EllipsisPosition := epEndEllipsis;
  LabelControl.AlignWithMargins := True;
  LabelControl.Margins.SetBounds(0,Px(5),0,0);
  LabelControl.Align := alClient;
  FPreview := TGlassesPreview.Create(Self);
  FPreview.Parent := RightPane;
  FPreview.Align := alClient;
  FPreview.OnGroupSelected := PreviewGroupSelected;
  UpdatePadControls;
end;

procedure TGlassesDialog.AddLensPresets(Parent: TWinControl; var Y: Integer);

  procedure AddRow(First, Last: TLensPreset; RowTop: Integer);
  const
    Gap = 6;
  var
    Count, ButtonWidth: Integer;
    Preset: TLensPreset;
    Button: TDarkButton;
  begin
    Count := Ord(Last)-Ord(First)+1;
    ButtonWidth := (FieldRight-FieldLeft-(Count-1)*Gap) div Count;
    for Preset := First to Last do
    begin
      Button := TDarkButton.Create(Self);
      Button.Parent := Parent;
      Button.DpiContext := FDpiContext;
      DesignBounds(Button,FieldLeft+(Ord(Preset)-Ord(First))*(ButtonWidth+Gap),RowTop,ButtonWidth,32);
      Button.Caption := LensPresetNames[Preset];
      Button.Tag := Ord(Preset);
      Button.Enabled := FReadOnly*LensPresetTracks[LensPresetModes[Preset]] = [];
      Button.OnClick := ApplyLensPreset;
    end;
  end;

begin
  CreateCaption(Parent,'レンズプリセット',FieldLeft,Y);
  AddRow(lpClear,lpAmber,Y+20);
  AddRow(lpGradientSmoke,lpGradientAmber,Y+58);
  Inc(Y,98);
  if FReadOnly*[gtTransparency..gtTransparencyBottom] <> [] then
  begin
    CreateCaption(Parent,'透明度に移動設定があります。',FieldLeft,Y-4).Font.Color := MutedText;
    Inc(Y,21);
  end;
end;

procedure TGlassesDialog.AddLensOpacityControls(Parent: TWinControl; var Y: Integer);
var
  Mode: TLensOpacityMode;
begin
  FLensOpacity := CreateChoiceBox(Parent,LensOpacityName,Y);
  for Mode := Low(TLensOpacityMode) to High(TLensOpacityMode) do
    FLensOpacity.Items.Add(LensOpacityNames[Mode]);
  FLensOpacity.OnChange := ChangeLensOpacity;
  Inc(Y,55);
  // 均一と上端は同じ位置を使い、方式に対応するスライダーだけを表示する。
  AddTrackEditor(gtTransparency,Y);
  AddTrackEditor(gtTransparencyTop,Y);
  AddTrackEditor(gtTransparencyBottom,Y+RowHeight);
  Inc(Y,2*RowHeight);
  UpdateLensOpacityControls;
end;

procedure TGlassesDialog.UpdateLensOpacityControls;
var
  Track: TGlassesTrack;
  ShowTrack: Boolean;
begin
  FLensOpacity.ItemIndex := Ord(FSettings.LensOpacity);
  for Track := gtTransparency to gtTransparencyBottom do
  begin
    ShowTrack := (Track = gtTransparency) = (FSettings.LensOpacity = lomUniform);
    FTrackCaptions[Track].Visible := ShowTrack;
    FSliders[Track].Visible := ShowTrack;
    FTrackValues[Track].Visible := ShowTrack;
  end;
end;

procedure TGlassesDialog.AddTrackEditor(Track: TGlassesTrack; Y: Integer);
var
  ParentPage: TWinControl;
  LabelControl: TLabel;
  Bar: TDarkHorizontalTrackBar;
  ValueLabel: TLabel;
begin
  ParentPage := FPages[Tracks[Track].Group];
  LabelControl := TLabel.Create(Self);
  LabelControl.Parent := ParentPage;
  LabelControl.Caption := Tracks[Track].Name;
  LabelControl.Left := Px(FieldLeft);
  LabelControl.Top := Px(Y+1);
  FTrackCaptions[Track] := LabelControl;

  Bar := TDarkHorizontalTrackBar.Create(Self);
  Bar.Parent := ParentPage;
  DesignBounds(Bar,FieldLeft-3,Y+19,FieldRight-FieldLeft+6,23);
  Bar.UseNativeWheel := False;
  Bar.PositionToolTip := ptNone;
  Bar.Min := Round(Tracks[Track].Minimum/Tracks[Track].Step);
  Bar.Max := Round(Tracks[Track].Maximum/Tracks[Track].Step);
  Bar.LineSize := 1;
  Bar.PageSize := Max(1,(Bar.Max-Bar.Min) div 10);
  Bar.Position := Round(FSettings.Values[Track]/Tracks[Track].Step);
  Bar.Tag := Ord(Track);
  Bar.Enabled := not (Track in FReadOnly);
  FSliders[Track] := Bar;
  LabelControl.FocusControl := Bar;

  ValueLabel := TLabel.Create(Self);
  ValueLabel.Parent := ParentPage;
  ValueLabel.AutoSize := False;
  ValueLabel.Alignment := taRightJustify;
  DesignBounds(ValueLabel,FieldRight-60,Y+1,60,20);
  ValueLabel.Font.Name := 'Consolas';
  FTrackValues[Track] := ValueLabel;
  ShowTrackValue(Track);
  Bar.OnChange := ChangeSlider;
end;

procedure TGlassesDialog.ShowTrackValue(Track: TGlassesTrack);
begin
  FTrackValues[Track].Caption := FloatToStr(FSettings.Values[Track],TFormatSettings.Invariant);
  if Track = gtBodyScale then
    FTrackValues[Track].Caption := FTrackValues[Track].Caption+'%';
  if FSliders[Track].Enabled then
    FTrackValues[Track].Font.Color := clWhite
  else
    FTrackValues[Track].Font.Color := DarkThemeTextDisabled;
end;

procedure TGlassesDialog.SelectGroup(Sender: TObject; ATag: Integer);
var
  Group: TGlassesGroup;
begin
  if not InRange(ATag,Ord(Low(TGlassesGroup)),Ord(High(TGlassesGroup))) then Exit;
  if Visible and (Sender <> Self) and FPageToolbar.Items[ATag].CanFocus then
    FPageToolbar.Items[ATag].SetFocus;
  FPageControl.ActivePageIndex := ATag;
  for Group := Low(TGlassesGroup) to High(TGlassesGroup) do
    FPageToolbar.Items[Ord(Group)].Down := Ord(Group) = ATag;
  if Assigned(FPreview) then FPreview.UpdateGroup(TGlassesGroup(ATag));
end;

procedure TGlassesDialog.PreviewGroupSelected(Sender: TObject; Group: TGlassesGroup);
begin
  SelectGroup(Self,Ord(Group));
end;

procedure TGlassesDialog.ToolbarKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
var
  Page: Integer;
begin
  if Shift <> [] then Exit;
  Page := TToolbarIconItem(Sender).Tag;
  case Key of
    VK_LEFT: Page := Max(Ord(Low(TGlassesGroup)),Page-1);
    VK_RIGHT: Page := Min(Ord(High(TGlassesGroup)),Page+1);
    VK_RETURN,VK_SPACE: ;
  else
    Exit;
  end;
  Key := 0;
  SelectGroup(Sender,Page);
end;

procedure TGlassesDialog.CMDialogKey(var Message: TCMDialogKey);
var
  Key: Word;
begin
  if ActiveControl is TToolbarIconItem then
  begin
    Key := Message.CharCode;
    ToolbarKeyDown(ActiveControl,Key,KeyDataToShiftState(Message.KeyData));
    if Key = 0 then
    begin
      Message.Result := 1;
      Exit;
    end;
  end;
  inherited;
end;

procedure TGlassesDialog.SelectType(Sender: TObject);
begin
  if (FRim.ItemIndex < 0) or (FLens.ItemIndex < 0) or (FPads.ItemIndex < 0) or (FDepthOrigin.ItemIndex < 0) or
    (FTempleDepth.ItemIndex < 0) then Exit;
  FSettings.Rim := TGlassesRim(FRim.ItemIndex);
  FSettings.Lens := TGlassesLens(FLens.ItemIndex);
  FSettings.DepthOrigin := TGlassesDepthOrigin(FDepthOrigin.ItemIndex);
  FSettings.TempleDepth := TTempleDepthMode(FTempleDepth.ItemIndex);
  FSettings.Pads := TPadStyle(FPads.ItemIndex);
  UpdatePadControls;
  SettingsChanged;
end;

procedure TGlassesDialog.SettingsChanged;
begin
  if Assigned(FOnSettingsChange) then FOnSettingsChange(Self);
end;

procedure TGlassesDialog.UpdatePadControls;
var
  Track: TGlassesTrack;
begin
  for Track := gtPadSize to gtPadSpacing do
  begin
    FSliders[Track].Enabled := (FSettings.Pads <> psNone) and not (Track in FReadOnly);
    ShowTrackValue(Track);
  end;
end;

procedure TGlassesDialog.CloseEditor(Sender: TObject);
begin
  Close;
end;

procedure TGlassesDialog.ChangeSlider(Sender: TObject);
var
  Track: TGlassesTrack;
  Value: Double;
begin
  Track := TGlassesTrack(TDarkHorizontalTrackBar(Sender).Tag);
  if not FSliders[Track].Enabled then Exit;
  Value := LimitTrack(Track,FSliders[Track].Position*Tracks[Track].Step);
  if FSettings.Values[Track] = Value then Exit;
  FSettings.Values[Track] := Value;
  ShowTrackValue(Track);
  SettingsChanged;
end;

procedure ApplyPickerTheme(Container: TWinControl);
var
  I: Integer;
  Control: TControl;
begin
  for I := 0 to Container.ControlCount-1 do
  begin
    Control := Container.Controls[I];
    if Control is TPanel then
    begin
      TPanel(Control).ParentBackground := False;
      TPanel(Control).Color := DarkThemePanelBackground;
      TPanel(Control).Font.Color := DarkThemePanelText;
    end;
    if Control is TEdit then
    begin
      TEdit(Control).Color := DarkThemeEditBackground;
      TEdit(Control).Font.Color := DarkThemeEditText;
      SetWindowTheme(TEdit(Control).Handle,'DarkMode_CFD',nil);
    end;
    if Control is TWinControl then ApplyPickerTheme(TWinControl(Control));
  end;
end;

procedure TGlassesDialog.ApplyLensPreset(Sender: TObject);
var
  Preset: TLensPreset;
  Mode: TLensOpacityMode;
  LensColor: Cardinal;
  TopTransparency, BottomTransparency: Double;

  procedure SetTransparency(Track: TGlassesTrack; Transparency: Double);
  begin
    // トラックバーの変更通知より先に控えを更新し、プリセット全体で一度だけ描画を要求する。
    FSettings.Values[Track] := Transparency;
    FSliders[Track].Position := Round(Transparency/Tracks[Track].Step);
    ShowTrackValue(Track);
  end;

begin
  Preset := TLensPreset(TDarkButton(Sender).Tag);
  Mode := LensPresetModes[Preset];
  // プリセットが変更する値に移動設定がある場合は、色を含めて適用しない。
  if FReadOnly*LensPresetTracks[Mode] <> [] then Exit;
  BottomTransparency := Tracks[gtTransparencyBottom].Initial;
  case Preset of
    lpSmoke, lpGradientSmoke:
      begin
        LensColor := $262B34;
        TopTransparency := 28;
      end;
    lpAmber, lpGradientAmber:
      begin
        LensColor := $B87532;
        TopTransparency := 60;
        BottomTransparency := 94;
      end;
  else
    LensColor := Materials[gmLens].Color;
    TopTransparency := Tracks[gtTransparency].Initial;
  end;

  FSettings.Colors[gmLens] := LensColor;
  FSwatches[gmLens].Brush.Color := ColorToVcl(LensColor);
  FSettings.LensOpacity := Mode;
  if Mode = lomGradient then
  begin
    SetTransparency(gtTransparencyTop,TopTransparency);
    SetTransparency(gtTransparencyBottom,BottomTransparency);
  end
  else
    SetTransparency(gtTransparency,TopTransparency);
  UpdateLensOpacityControls;
  SettingsChanged;
end;

procedure TGlassesDialog.ChangeLensOpacity(Sender: TObject);
begin
  if FLensOpacity.ItemIndex < 0 then Exit;
  FSettings.LensOpacity := TLensOpacityMode(FLensOpacity.ItemIndex);
  UpdateLensOpacityControls;
  SettingsChanged;
end;

procedure TGlassesDialog.ChangeColor(Sender: TObject);
var
  Material: TGlassesMaterial;
  Color: TColor;
  Picker: TFormColorPickerDialog;

begin
  Material := TGlassesMaterial(TDarkButton(Sender).Tag);
  Color := ColorToVcl(FSettings.Colors[Material]);
  Picker := TFormColorPickerDialog.Create(Self);
  try
    Picker.PopupMode := pmExplicit;
    Picker.PopupParent := Self;
    Picker.Position := poOwnerFormCenter;
    Picker.ScaleForPPI(FLayoutDpi);
    Picker.Panel1.Visible := False;
    Picker.ClientHeight := Picker.ClientHeight-Picker.Panel1.Height;
    Picker.Color := Color;
    ApplyPickerTheme(Picker);
    ApplyDarkCaption(Picker.Handle);
    Picker.ShowModal;
    Color := ColorToRGB(Picker.Color);
  finally
    Picker.Free;
  end;
  FSettings.Colors[Material] := Cardinal(GetRValue(Color)) shl 16 or
    Cardinal(GetGValue(Color)) shl 8 or GetBValue(Color);
  FSwatches[Material].Brush.Color := Color;
  SettingsChanged;
end;

end.
