{ MIT License

Copyright (c) 2020 Viacheslav Komenda

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE. }
unit dwedhndl;
{ TODO: Refactor it. Too big. }
interface

uses dwedtype, event, dwedcmd;

function execute_command(var ctx:TEditorContext; command:TEditorCommand):integer;

function process_event(var ctx : TEditorContext; var e : TEvent) : integer;

implementation

uses dwedhelp, scr, kminput, cstring, scrui, strs, str, dwedscru, dwedutil,
dwedaddo, dwedhl, dwedlnch, system2, wincb, dwedtbl, dwedmenu,
unredo, strsdos, dwedundo, textcell, dwedsave, startmem, dwedrcv, dwedsess, safesave;

{$F+}
const
handlers : PEventHandler = nil;

function hk_default(var ctx : TEditorContext; event : PEvent) : integer;forward;
function handle_mouse(var ctx : TEditorContext; event : PEvent) : integer;forward;
procedure check_begin_selection(var ctx:TEditorContext);forward;
function hk_cb_paste(var ctx:TEditorContext; event:PEvent):integer;forward;
function hk_cb_copy(var ctx:TEditorContext; event:PEvent):integer;forward;
function hk_cb_cut(var ctx:TEditorContext; event:PEvent):integer;forward;

{$F-}
procedure reg_handler(scancode : byte; is_ctrl, is_shift, is_alt, reset_selection : boolean; proc : pointer);
var     h : PEventHandler;
begin
        h:=startup_alloc(sizeof(TEventHandler),'keyboard handlers');
        h^.next := handlers;
        h^.proc := proc;
        h^.reset_selection := reset_selection;
        h^.event.scancode := scancode;
        h^.event.ctrl_keys := ctrl_key_word(is_ctrl, is_shift, is_alt);
        handlers := h;
end;

function compare_event(var e1, e2 : TEvent) : boolean;
begin
        compare_event := (e1.scancode = e2.scancode)
                        and (e1.ctrl_keys = e2.ctrl_keys);
end;

function lookop_event_handler(var e : TEvent) : PEventHandler;
var     h : PEventHandler;
begin
        h := handlers;
        while h <> nil do begin
                if compare_event(e, h^.event) then break;
                h := h^.next;
        end;
        lookop_event_handler := h;
end;

function command_for(proc:pointer; var e:TEvent):TEditorCommand;forward;
function run_action(var ctx:TEditorContext; var e:TEvent; command:TEditorCommand;
                    callback:pointer; reset_selection:boolean):integer;forward;

function process_event(var ctx : TEditorContext; var e : TEvent) : integer;
var     h         : PEventHandler;
        r         : integer;
        prev_scrx : integer;
        proc      : TEventProc;
        command   : TEditorCommand;
        group     : integer;
        vertical  : boolean;
        original  : PFileContext;
        desired   : integer;
function refused:integer;
begin
        if ctx.current=original then ctx.current^.editor.desired_cell:=desired;
        refused:=SCRU_FULL;
end;
begin
        original:=ctx.current; desired:=ctx.current^.editor.desired_cell;
        r := SCRU_NONE;
        vertical:=(e.etype=KEYBOARD) and (e.scancode in [SCAN_UP,SCAN_DOWN])
                  and ((e.ctrl_keys and (key_ctrl or key_alt))=0);
        if not vertical then ctx.current^.editor.desired_cell:=-1;
        group := menu_request(e);
        if group >= 0 then begin
                command := choose_menu(ctx,group);
                r := run_action(ctx,e,command,nil,false);
                if r=SCRU_FAILED then begin process_event:=refused; exit end;
                if r <> SCRU_QUIT then r := norm_xy(ctx,SCRU_FULL);
                process_event := r;
                exit;
        end;
        if (e.etype = KEYBOARD) then begin
                prev_scrx := ctx.current^.scrx;
                h := lookop_event_handler(e);
                if h <> nil then begin
                        proc := TEventProc(h^.proc);
                        command := command_for(h^.proc,e);
                        r := run_action(ctx,e,command,h^.proc,h^.reset_selection);
                        if r=SCRU_QUIT then begin process_event:=r; exit end;
                        if r=SCRU_FAILED then begin process_event:=refused; exit end;
                        if (command=CMD_NONE) and h^.reset_selection and ctx.current^.editor.selection then begin
                                ctx.current^.editor.selection := false;
                                r := SCRU_FULL;
                        end;
                end else r := run_action(ctx,e,CMD_NONE,@hk_default,false);
                if r=SCRU_FAILED then begin process_event:=refused; exit end;
                if prev_scrx <> ctx.current^.scrx then r := SCRU_FULL;
        end else if e.etype in [MOUSE_MOVE,
                MOUSE_PRESS_B1, MOUSE_PRESS_B2,
                MOUSE_RELEASE_B1, MOUSE_RELEASE_B2 ] then begin
                if (e.mouse_y > 0) and (e.mouse_y < ctx.config.height) then
                        r := handle_mouse(ctx, @e);
        end;
        if not vertical then ctx.current^.editor.desired_cell:=-1;
        if r <> SCRU_NONE then r := norm_xy(ctx, r);
        process_event := r;
end;

{$F+}
function goto_mouse(var ctx : TEditorContext; event : PEvent) : integer;
var     r, step, steps : integer;
        line           : EditorStr;
begin
        commit(ctx);
        dec(event^.mouse_y);
        if ctx.current^.scry > event^.mouse_y then step := -1 else step := 1;
        steps := 0;
        while ctx.current^.scry <> event^.mouse_y do begin
                if step < 1 then line := strs.go_prev(ctx.current^.cline)
                else line := strs.go_next(ctx.current^.cline);
                if line = nil then break;
                inc(steps);
                ctx.current^.cline := line;
                inc(ctx.current^.scry, step);
        end;
        if steps = 0 then r := SCRU_CLINE else begin
                load_ed(ctx);
                r := SCRU_FULL;
        end;
        with ctx.current^ do begin
                editor.x:=byte_at_cell(editor.line,event^.mouse_x+scrx,config^.tab_size);
                editor.desired_cell:=-1;
        end;
        goto_mouse := r;
end;

const
MM_T1 : string[8] = ' Paste ' + #0;
MM_T2 : string[24] = ' Cut '+#$0a+' Copy ' + #0;
MM_T3 : string[24] = ' Cut '+#$0a+' Copy '+#$0a+' Paste ' + #0;

function handle_mouse(var ctx : TEditorContext; event : PEvent) : integer;
var     r, mt, x, y : integer;
        menu        : string;
        have_cb     : boolean;
        key         : word;
        selItem     : integer;
begin
        r := SCRU_NONE;
        if event^.etype = MOUSE_PRESS_B1 then begin
                commit(ctx);
                if (ctx.current^.editor.selection) then begin 
                        r := goto_mouse(ctx, event);
                        ctx.current^.editor.selection := false;
                        r := SCRU_FULL;
                end else begin
                        if event^.ctrl_keys = key_shift then begin
                                check_begin_selection(ctx);
                                r := goto_mouse(ctx, event);
                                r := SCRU_FULL;
                        end else begin
                                r := goto_mouse(ctx, event);
                        end;
                end;
        end else if (event^.etype = MOUSE_MOVE) and event^.mouse_left then begin
                if not ctx.current^.editor.selection then check_begin_selection(ctx);
                r := goto_mouse(ctx, event);
                r := SCRU_FULL;
        end else if event^.etype = MOUSE_PRESS_B2 then begin
                mt := -1;
                have_cb := strlen(ctx.clipboard) <> 0;
                if ctx.current^.editor.selection then begin
                        if have_cb then begin
                                menu := MM_T3;
                                mt := 3;
                        end else begin
                                menu := MM_T2;
                                mt := 2;
                        end;
                end else if have_cb then begin
                        menu := MM_T1;
                        mt := 1;
                end;
                if mt > 0 then begin
                        selItem := 0;
                        x := event^.mouse_x; y := event^.mouse_y;
                        if y + 5 > ctx.config.height then y := ctx.config.height - 5;
                        if x + 10 > ctx.config.width then x := ctx.config.width - 10;
                        while true do begin
                                vmenu(event^, x, y, 10, mt + 2,
                                        ctx.config.color.menu,
                                        ctx.config.color.menu_sel,
                                        '', @menu[1], selItem);
                                with event^ do begin
                                        if etype in [MOUSE_PRESS_B1, MOUSE_PRESS_B2] then begin selItem := -1; break; end;
                                        if etype <> KEYBOARD then continue;
                                        if scancode = SCAN_ESC then break;
                                        if scancode = SCAN_ENTER then break;
                                end;
                        end;
                        if event^.scancode = SCAN_ENTER then begin
                                if ((mt = 1) and (selItem = 0))
                                or ((mt = 3) and (selItem = 2))
                                then begin
                                        r:=run_action(ctx,event^,CMD_PASTE,nil,false)
                                end else if ((mt = 2) and (selItem = 0))
                                or ((mt = 3) and (selItem = 0))
                                then begin
                                        r:=run_action(ctx,event^,CMD_CUT,nil,false)
                                end else if ((mt = 2) and (selItem = 1))
                                or ((mt = 3) and (selItem = 1))
                                then begin
                                        r:=run_action(ctx,event^,CMD_COPY,nil,false)
                                end;
                        end;
                        r := SCRU_FULL;
                end;
        end;
        handle_mouse := r;
end;

function hk_up(var ctx : TEditorContext; event : PEvent) : integer;
begin
        hk_up := move_line(ctx,false,false);
end;

function hk_down(var ctx : TEditorContext; event : PEvent) : integer;
begin
        hk_down := move_line(ctx,true,false);
end;

function hk_left(var ctx : TEditorContext; event : PEvent):integer;
begin
        hk_left := move_char(ctx,false,false);
end;

function hk_right(var ctx : TEditorContext; event : PEvent):integer;
begin
        hk_right := move_char(ctx,true,false);
end;

function hk_pgup(var ctx : TEditorContext; event : PEvent):integer;
begin
        hk_pgup := go_page_up(ctx);
end;

function hk_pgdown(var ctx : TEditorContext; event : PEvent):integer;
begin
        hk_pgdown := go_page_down(ctx);
end;

function hk_home(var ctx:TEditorContext; event:PEvent):integer;
begin
        hk_home := go_line_begin(ctx);
end;

function hk_end(var ctx:TEditorContext; event:PEvent):integer;
begin
        hk_end := go_line_end(ctx);
end;

procedure check_begin_selection(var ctx:TEditorContext);
begin
        with ctx.current^ do begin
                with editor do begin
                        if selection then exit;
                        selection := true;
                        sel_x := x;
                end;
                commit(ctx);
                editor.sel_row := strs.get_num(cline);
        end;
end;

function hk_sup(var ctx:TEditorContext; event:PEvent):integer;
begin
        hk_sup:=move_line(ctx,false,true);
end;

function hk_sdown(var ctx:TEditorContext; event:PEvent):integer;
begin
        hk_sdown:=move_line(ctx,true,true);
end;

function hk_sleft(var ctx:TEditorContext; event:PEvent):integer;
begin
        hk_sleft:=move_char(ctx,false,true);
end;

function hk_sright(var ctx:TEditorContext; event:PEvent):integer;
begin
        hk_sright:=move_char(ctx,true,true);
end;

function hk_spgup(var ctx:TEditorContext; event:PEvent):integer;
var     r : integer;
begin
        check_begin_selection(ctx);
        r := go_page_up(ctx);
        if r < SCRU_CLINE then r := SCRU_CLINE;
        load_ed(ctx);
        hk_spgup := r;
end;

function hk_spgdown(var ctx:TEditorContext; event:PEvent):integer;
var     r : integer;
begin
        check_begin_selection(ctx);
        r := go_page_down(ctx);
        if r < SCRU_CLINE then r := SCRU_CLINE;
        hk_spgdown := r;
end;

function hk_shome(var ctx:TEditorContext; event:PEvent):integer;
var     r : integer;
begin
        check_begin_selection(ctx);
        r := go_line_begin(ctx);
        if r < SCRU_CLINE then r := SCRU_CLINE;
        hk_shome := r;
end;

function hk_send(var ctx:TEditorContext; event:PEvent):integer;
var     r : integer;
begin
        check_begin_selection(ctx);
        r := go_line_end(ctx);
        if r < SCRU_CLINE then r := SCRU_CLINE;
        hk_send := r;
end;

function hk_file_begin(var ctx:TEditorContext; event:PEvent):integer;
begin
        commit(ctx);
        with ctx.current^ do begin
                cline := rline;
                scry := 0;
                scrx := 0;
                editor.x := 1;
        end;
        load_ed(ctx);
        hk_file_begin := SCRU_FULL;
end;

function hk_file_end(var ctx:TEditorContext; event:PEvent):integer;
begin
        commit(ctx);
        spinner_start;
        with ctx.current^ do begin
                while not strs.is_last(cline) do cline := strs.go_next(cline);
                scrx := 0;
                scry := config^.height - 2;
                editor.x := 1;
        end;
        load_ed(ctx);
        spinner_stop;
        hk_file_end := SCRU_FULL;
end;

function hk_ins(var ctx:TEditorContext; event:PEvent):integer;
begin
        ctx.ins := not ctx.ins;
        hk_ins := SCRU_CLINE;
end;

function hk_enter(var ctx:TEditorContext; event:PEvent):integer;
var     s    : string;
        i, r : integer;
begin
        r := SCRU_FULL;
        commit(ctx);
        if (not ctx.current^.editor.selection) and is_in_table(ctx, event) then r := tbl_append_row(ctx, event) else begin
                if ctx.current^.editor.selection then begin
                        if not delete_selected(ctx) then begin hk_enter:=SCRU_FULL; exit end;
                        with ctx.current^ do total := strs.renum(rline);
                end;
                s := '';
                with ctx.current^ do begin
                        for i := 1 to length(editor.line) do begin
                                if (i<editor.x) and (editor.line[i] in [' ',#9]) then
                                        s:=s+editor.line[i] else break;
                        end;
                        cline := strs.split(cline, editor.x);
                        if strs.is_first(cline) then rline := cline;
                        if scry <> config^.height - 2 then inc(scry);
                        editor.x := 1;
                        cline := strs.go_next(cline);
                        total := strs.renum(rline);
                        load_ed(ctx);
                        if length(s) <> 0 then editor.line := s + editor.line;
                        chg := true;
                        editor.chg := length(s) <> 0;
                        editor.x := length(s) + 1;
                        scrx := 0;
                end;
        end;
        hk_enter := r;
end;

{ Save outcomes are shared by Save, Save As, Save All, Close and Exit. }
{$F-}
type TSaveOutcome = (SAVE_OK, SAVE_CANCELLED, SAVE_FAILED);

function ask_choice(var ctx:TEditorContext; title, message, buttons:string):ANSWER;
var choice:ANSWER;
begin
        if not scr.push then begin ask_choice:=CANCEL; exit end;
        choice:=scrui.choice_box(ctx.config.color.menu,ctx.config.color.menu_sel,
                title,message,buttons);
        scr.pop;
        ask_choice:=choice;
end;

function save_document(var ctx:TEditorContext; choose_name:boolean):TSaveOutcome;
var e:TEvent; newname,msg:string; errCode:integer; accepted:boolean;
begin
        save_document:=SAVE_FAILED;
        if not try_commit(ctx,errCode) then begin handle_error(ctx,errCode); exit end;
        save_document:=SAVE_CANCELLED;
        if not pending_save_dialog(ctx,false) then exit;
        newname:=ctx.current^.fname;
        if choose_name or (newname='') then begin
                msg:=' Save file to :'; accepted:=false;
                fillchar(e,sizeof(e),0);
                scr.cln(0,0,ctx.config.color.top);
                scr.print(0,0,ctx.config.color.top,msg);
                repeat
                        scr.show;
                        scrui.editstr(e,length(msg)+1,0,ctx.config.color.top,newname,32,255);
                        if e.etype=KEYBOARD then begin
                                if e.scancode=SCAN_ESC then exit;
                                if e.scancode=SCAN_ENTER then accepted:=true;
                        end else if e.etype<>MOUSE_MOVE then exit;
                until accepted;
                newname:=trim(newname);
                if newname='' then exit;
        end;
        if (newname<>ctx.current^.fname) and FileExists(newname) then
                if ask_choice(ctx,'Replace file',
                        'Replace existing "'+mk_short_name(newname)+'"?',
                        '[Y Replace]  [N Keep]  [C Cancel]')<>YES then exit;
        scr.cln(0,0,ctx.config.color.top);
        scr.print(1,0,ctx.config.color.top,'Save "'+newname+'"'); scr.show;
        strs.to_file(ctx.pending_save,newname,ctx.current^.rline,ctx.current^.format,errCode,@save_file_progress);
        if errCode<>0 then begin
                handle_error(ctx,errCode);
                save_document:=SAVE_FAILED;
        end else begin
                ctx.current^.fname:=newname;
                ctx.current^.sfname:=mk_short_name(newname);
                ctx.current^.chg:=false;
                undo_saved(ctx.current^.history);
                save_document:=SAVE_OK;
        end;
        accepted:=pending_save_dialog(ctx,false);
        if (errCode=0) and accepted then resolve_saved_recovery(ctx);
end;

function may_close_document(var ctx:TEditorContext):boolean;
var error:integer;
begin
        may_close_document:=false;
        if not try_commit(ctx,error) then begin handle_error(ctx,error); exit end;
        may_close_document:=true;
        if not ctx.current^.chg then exit;
        dwedscru.update(ctx,SCRU_FULL);
        case ask_choice(ctx,'Unsaved changes',
                'Save changes to "'+ctx.current^.sfname+'"?',
                '[Y Save]  [N Discard]  [C Cancel]') of
        YES:may_close_document:=save_document(ctx,false)=SAVE_OK;
        CANCEL:may_close_document:=false;
        end;
end;

{$F+}
function hk_esc(var ctx:TEditorContext; event:PEvent):integer;
var current,original:PFileContext; error:integer;
begin
        hk_esc:=SCRU_FULL;
        if not try_commit(ctx,error) then begin handle_error(ctx,error); exit end;
        original:=ctx.current; current:=ctx.all;
        while current<>nil do begin
                ctx.current:=current;
                if not may_close_document(ctx) then begin hk_esc:=SCRU_FULL; exit end;
                current:=current^.next;
        end;
        ctx.current:=original;
        if pending_save_dialog(ctx,true) then hk_esc:=SCRU_QUIT
        else hk_esc:=SCRU_FULL;
end;

function hk_save(var ctx:TEditorContext; event:PEvent):integer;
var original:PFileContext; outcome:TSaveOutcome; error:integer;
begin
        hk_save:=SCRU_FULL;
        if not try_commit(ctx,error) then begin handle_error(ctx,error); exit end;
        original:=ctx.current;
        if (event^.ctrl_keys and key_shift)<>0 then begin
                ctx.current:=ctx.all;
                while ctx.current<>nil do begin
                        if not try_commit(ctx,error) then begin handle_error(ctx,error); exit end;
                        if ctx.current^.chg then
                                if save_document(ctx,false)<>SAVE_OK then exit;
                        ctx.current:=ctx.current^.next;
                end;
                ctx.current:=original;
        end else outcome:=save_document(ctx,false);
end;

function hk_save_as(var ctx:TEditorContext; event:PEvent):integer;
var outcome:TSaveOutcome;
begin
        outcome:=save_document(ctx,true);
        hk_save_as:=SCRU_FULL;
end;

function hk_dos_screen(var ctx:TEditorContext; event:PEvent):integer;
begin
        scr.pick;
        scr.show;
        kbd_reset;
        kbd_getkey;
        hk_dos_screen := SCRU_FULL;
end;

function hk_bs(var ctx:TEditorContext; event:PEvent):integer;
var     r : integer;
        s : string;
        merged : boolean;
begin
        r := SCRU_NONE;
        if ctx.current^.editor.selection then begin
                commit(ctx);
                if not delete_selected(ctx) then begin hk_bs:=SCRU_FULL; exit end;
                ctx.current^.total := strs.renum(ctx.current^.rline);
                r := SCRU_FULL;
        end else begin
                if ctx.current^.editor.x = 1 then begin
                        if not strs.is_first(ctx.current^.cline) then begin
                                commit(ctx);
                                with ctx.current^ do begin
                                        cline := strs.go_prev(cline);
                                        strs.get(cline, s);
                                        cline := strs.merge(cline, merged);
                                        if merged then begin
                                                rline := strs.go_first(cline);
                                                if scry <> 0 then dec(scry);
                                                total := strs.renum(rline);
                                                chg := true;
                                                editor.x := length(s) + 1;
                                        end else begin
                                                cline := strs.go_next(cline);
                                        end;
                                end;
                                if merged then begin
                                        load_ed(ctx);
                                        r := SCRU_FULL;
                                end;
                        end;
                end else begin
                        with ctx.current^ do begin
                                System.delete(editor.line, editor.x - 1, 1);
                                dec(editor.x);
                                editor.chg := true;
                        end;
                        r := SCRU_CLINE;
                end;
        end;
        hk_bs := r;
end;

function hk_del(var ctx:TEditorContext; event:PEvent):integer;
var     r : integer;
        merged : boolean;
begin
        r := SCRU_NONE;
        if ctx.current^.editor.selection then begin
                commit(ctx);
                if not delete_selected(ctx) then begin hk_del:=SCRU_FULL; exit end;
                ctx.current^.total := strs.renum(ctx.current^.rline);
                r := SCRU_FULL;
        end else begin
                if ctx.current^.editor.x > length(ctx.current^.editor.line) then begin
                        commit(ctx);
                        with ctx.current^ do begin
                                cline := strs.merge(cline, merged);
                                if merged then begin
                                        if strs.is_first(cline) then rline := cline;
                                        total := strs.renum(rline);
                                        chg := true;
                                end;
                        end;
                        if merged then begin
                                load_ed(ctx);
                                r := SCRU_FULL;
                        end;
                end else begin
                        with ctx.current^ do begin
                                System.delete(editor.line, editor.x, 1);
                                editor.chg := true;
                        end;
                        r := SCRU_CLINE;
                end;
        end;
        hk_del := r;
end;

function hk_cb_cut(var ctx:TEditorContext; event:PEvent):integer;
begin
        if ctx.current^.editor.selection then begin
                if not selection_fits(ctx) then begin hk_cb_cut:=SCRU_FULL; exit end;
                if not copy_selected(ctx) then begin hk_cb_cut:=SCRU_FULL; exit end;
                if not delete_selected(ctx) then begin hk_cb_cut:=SCRU_FULL; exit end;
                with ctx.current^ do total := strs.renum(rline);
                hk_cb_cut := SCRU_FULL;
        end else hk_cb_cut := SCRU_NONE;
end;

function hk_cb_cutline(var ctx:TEditorContext; event:PEvent):integer;
var     clinenum : longint;
        r, x     : integer;
begin
        if (not ctx.current^.editor.selection) and (not strs.is_last(ctx.current^.cline)) then begin
                commit(ctx);
                clinenum := strs.get_num(ctx.current^.cline);
                x := ctx.current^.editor.x;
                go_line_begin(ctx);
                go_line_down(ctx);
                with ctx.current^.editor do begin
                        selection := true;
                        sel_x := 1;
                end;
                ctx.current^.editor.sel_row := clinenum;
                r := hk_cb_cut(ctx, event);
                ctx.current^.editor.x := x;
        end else r := SCRU_NONE;
        hk_cb_cutline := r;
end;

function hk_cb_copy(var ctx:TEditorContext; event:PEvent):integer;
begin
        hk_cb_copy:=SCRU_NONE;
        if ctx.current^.editor.selection then
                if not copy_selected(ctx) then hk_cb_copy:=SCRU_FULL;
end;

function hk_cb_paste(var ctx:TEditorContext; event:PEvent):integer;
var error:integer; changed:boolean;
begin
        commit(ctx);
        error:=refresh_clipboard(ctx);
        if error<>0 then handle_error(ctx,error)
        else changed:=replace_text(ctx,ctx.clipboard,CB_SIZE,false);
        hk_cb_paste:=SCRU_FULL;
end;

function hk_goto_line(var ctx:TEditorContext; event:PEvent):integer;
var     r          : integer;
        lNumStr    : string;
        msg        : string;
        lnum       : longint;
        newLine    : EditorStr;
        start_find : boolean;
begin
        r := SCRU_CLINE;
        lnum := 0;
        lNumStr := '';
        msg := ' Goto line (1-'+ltoa(ctx.current^.total)+') :';
        scr.cln(0, 0, ctx.current^.config^.color.top);
        scr.print(0, 0, ctx.current^.config^.color.top, msg);
        while true do begin
                scrui.editstr(event^, length(msg) + 1, 0, ctx.current^.config^.color.top, lNumStr, 12, 12);
                if event^.etype = KEYBOARD then begin
                        if event^.scancode = SCAN_ESC then begin start_find := false; break; end;
                        if event^.scancode = SCAN_ENTER then begin start_find := true; break; end;
                end else if event^.etype <> MOUSE_MOVE then begin start_find := false; break; end;
        end;
        if start_find then begin
                lnum := atol(lNumStr, -1);
                start_find := (lnum >= 1) and (lnum <= ctx.current^.total);
        end;
        if start_find then begin
                newLine := strs.find_num(ctx.current^.rline, lnum);
                if newLine <> nil then begin
                        commit(ctx);
                        ctx.current^.cline := newLine;
                        load_ed(ctx);
                        r := SCRU_FULL;
                end;
        end;
        hk_goto_line := r;
end;

function hk_word_left(var ctx:TEditorContext; event:PEvent):integer;
begin
        hk_word_left := go_word_left(ctx);
end;

function hk_word_right(var ctx:TEditorContext; event:PEvent):integer;
begin
        hk_word_right := go_word_right(ctx);
end;

function hk_word_sleft(var ctx:TEditorContext; event:PEvent):integer;
begin
        check_begin_selection(ctx);
        hk_word_sleft := go_word_left(ctx);
end;

function hk_word_sright(var ctx:TEditorContext; event:PEvent):integer;
begin
        check_begin_selection(ctx);
        hk_word_sright := go_word_right(ctx);
end;

function hk_tab(var ctx:TEditorContext; event:PEvent):integer;
const tab_text:pchar=#9;
var r:integer;
begin
        r:=SCRU_FULL;
        if (not ctx.current^.editor.selection) and is_in_table(ctx,event) then r:=tbl_next_column(ctx,event)
        else if ctx.current^.editor.selection then begin
                if not change_indent(ctx,false) then begin hk_tab:=SCRU_FULL; exit end;
        end else begin
                commit(ctx);
                with ctx.current^ do
                        if (not ctx.ins) and (editor.x<=length(editor.line)) then begin
                                editor.selection:=true;
                                editor.sel_row:=strs.get_num(cline);
                                editor.sel_x:=editor.x+1;
                        end;
                if not replace_text(ctx,tab_text,2,false) then begin hk_tab:=SCRU_FULL; exit end;
        end;
        hk_tab:=r;
end;

function hk_shift_tab(var ctx:TEditorContext; event:PEvent):integer;
begin
        if (not ctx.current^.editor.selection) and is_in_table(ctx,event) then hk_shift_tab:=tbl_prev_column(ctx,event)
        else begin
                if not change_indent(ctx,true) then begin hk_shift_tab:=SCRU_FULL; exit end;
                hk_shift_tab:=SCRU_FULL;
        end;
end;

function hk_default(var ctx:TEditorContext; event:PEvent):integer;
var     r, len  : integer;
        c       : char;
        changed : boolean;
        deleted : boolean;
begin
        r := SCRU_NONE;
        c := event^.ascii;
        changed := false;
        deleted := false;
        len := length(ctx.current^.editor.line);

        if (event^.ctrl_keys and (key_ctrl or key_alt)) <> 0 then c:=#0;

        if (c >= ' ') then begin
                r := SCRU_CLINE;
                if ctx.current^.editor.selection then begin
                        if not delete_selected(ctx) then begin hk_default:=SCRU_FULL; exit end;
                        with ctx.current^ do total := strs.renum(rline);
                        r := SCRU_FULL;
                        deleted := true;
                        len := length(ctx.current^.editor.line);
                end;
                if (len + 1 = ctx.current^.editor.x) and (len <> 255) then begin
                               ctx.current^.editor.line := ctx.current^.editor.line + c;
                        changed := true;
                end else if ctx.ins and (len < 255) then begin
                        insert('' + c, ctx.current^.editor.line, ctx.current^.editor.x);
                        changed := true;
                end else if (ctx.current^.editor.x <= length(ctx.current^.editor.line)) and (not ctx.ins) then begin
                        ctx.current^.editor.line[ctx.current^.editor.x] := c;
                        changed := true;
                end;
        end;
        if changed then with ctx.current^ do begin
                       editor.chg := true;
                       inc(editor.x);
        end else if not deleted then r := SCRU_NONE;
        hk_default := r;
end;

function search(var ctx:TEditorContext; is_replace : boolean):EditorStr;
var     line        : EditorStr;
        searchText  : string;
        lineStr     : string;
        start_col   : integer;
        position    : integer;
begin
        searchText := ctx.search;
        if not ctx.searchCaseSens then upstr(searchText);
        start_col := ctx.current^.editor.x;
        line := ctx.current^.cline;
        while line <> nil do begin
                strs.get(line, lineStr);
                if not ctx.searchCaseSens then upstr(lineStr);
                position := pos(searchText, copy(lineStr, start_col, length(lineStr) - start_col + 1));
                if position <>0 then begin
                        ctx.current^.cline := line;
                        ctx.current^.scrx := 0;
                        ctx.current^.editor.x := start_col + position - 1;
                        if not is_replace then begin
                                ctx.current^.editor.selection:=true;
                                ctx.current^.editor.sel_row:=strs.get_num(line);
                                ctx.current^.editor.sel_x:=ctx.current^.editor.x;
                                inc(ctx.current^.editor.x,length(searchText));
                        end;
                        load_ed(ctx);
                        break;
                end;
                start_col := 1;
                line := strs.go_next(line);
        end;
        search := line;
end;

procedure search_not_found(var ctx:TEditorContext);
begin
        if not scr.push then exit;
        scrui.msg_box(ctx.current^.config^.color.top, 'Search / Replace', 'Substring not found.', '[ OK ]');
        scr.show;
        kbd_reset;
        kbd_getkey;
        scr.pop;
end;

function replacement_fits(var ctx:TEditorContext; first:EditorStr; column:integer; all_matches:boolean):boolean;
var line:EditorStr; body,needle:string; at,next,length_after:integer;
begin
        replacement_fits:=false; line:=first; needle:=ctx.search;
        if not ctx.searchCaseSens then upstr(needle);
        while line<>nil do begin
                strs.get(line,body); length_after:=length(body);
                if not ctx.searchCaseSens then upstr(body);
                next:=column;
                repeat
                        at:=pos(needle,copy(body,next,255));
                        if at=0 then break;
                        next:=next+at-1+length(needle);
                        inc(length_after,length(ctx.replace)-length(needle));
                        if length_after>255 then exit;
                        if not all_matches then begin replacement_fits:=true; exit end;
                until next>length(body);
                if not all_matches then break;
                line:=strs.go_next(line); column:=1;
        end;
        replacement_fits:=true;
end;

function find_again(var ctx:TEditorContext; is_replace:boolean):integer;
var line:EditorStr; searchText:string; ans:ANSWER; count:longint; checked_all:boolean;
begin
        find_again:=SCRU_FULL;
        commit(ctx);
        if ctx.search='' then exit;
        ctx.current^.editor.selection:=false;
        searchText:=ctx.search;
        line:=search(ctx,is_replace);
        if line=nil then begin search_not_found(ctx); exit end;
        if not is_replace then exit;
        ans:=YES; count:=0; checked_all:=false;
        while line<>nil do begin
                norm_xy(ctx,SCRU_FULL); load_ed(ctx);
                ctx.current^.editor.selection:=true;
                ctx.current^.editor.sel_row:=strs.get_num(ctx.current^.cline);
                ctx.current^.editor.sel_x:=ctx.current^.editor.x+length(searchText);
                if ans<>ALL then begin
                        dwedscru.update(ctx,SCRU_FULL);
                        scr.cln(0,0,ctx.config.color.top);
                        scr.printhl(0,0,ctx.config.color.top,ctx.config.color.top_hl,
                                ' Replace it? ~Y~ Yes  ~N~ Skip  ~A~ All  ~Esc~ Stop');
                        scr.show; ans:=scrui.yes_no_all;
                end;
                if ans=CANCEL then begin ctx.current^.editor.selection:=false; break end;
                if ans=NO then inc(ctx.current^.editor.x,length(searchText))
                else begin
                        { Preflight every remaining match before an All operation.
                          A Pascal short-string insert must never truncate text. }
                        if not checked_all and not replacement_fits(ctx,line,ctx.current^.editor.x,ans=ALL) then begin
                                ctx.current^.editor.selection:=false;
                                if strs.supports_undo then transaction_abort(1006)
                                else handle_error(ctx,1006);
                                exit;
                        end;
                        if ans=ALL then checked_all:=true;
                        System.delete(ctx.current^.editor.line,ctx.current^.editor.x,length(searchText));
                        System.insert(ctx.replace,ctx.current^.editor.line,ctx.current^.editor.x);
                        ctx.current^.editor.chg:=true;
                        inc(ctx.current^.editor.x,length(ctx.replace)); inc(count);
                end;
                ctx.current^.editor.selection:=false;
                commit(ctx); line:=search(ctx,true);
        end;
        if (ans=ALL) and (count<>0) then begin
                if not scr.push then exit;
                scrui.msg_box(ctx.config.color.top,'Search / Replace',
                        'Replaced '+ltoa(count)+' string(s).','[ OK ]');
                scr.show; kbd_reset; kbd_getkey; scr.pop;
        end;
end;

function hk_find_again(var ctx:TEditorContext; event:PEvent):integer;
begin
        hk_find_again:=find_again(ctx,false);
end;

function single_line_search_text(value:string):boolean;
var i:integer;
begin
        single_line_search_text:=false;
        for i:=1 to length(value) do
                if (value[i]<#32) and (value[i]<>#9) then exit;
        single_line_search_text:=true;
end;

function start_find(var ctx:TEditorContext; event:PEvent; replacing:boolean):integer;
var     r              : integer;
        clinenum       : longint;
        sb_y, se_y     : longint;
        sb_x, se_x     : integer;
        msg            : string;
        searchStr      : string;
        replaceStr     : string;
        accepted       : boolean;
        searchCaseSens : boolean;
begin
        searchCaseSens := (event^.ctrl_keys and key_shift) <> 0;
        searchStr := ctx.search;
        if ctx.current^.editor.selection then begin
                get_sel_coord(ctx, sb_x, sb_y, se_x, se_y);
                clinenum := strs.get_num(ctx.current^.cline);
                if (clinenum = sb_y) and (clinenum = se_y) then begin
                        searchStr := copy(copy(ctx.current^.editor.line, sb_x, se_x - sb_x),1,sizeof(ctx.search)-1);
                end;
        end;
        r := SCRU_CLINE;
        replaceStr := ctx.replace;
        if searchCaseSens then msg := ' Search (case-sens) :'
        else msg := ' Search (case-insens) :';
        scr.cln(0, 0, ctx.current^.config^.color.top);
        scr.print(0, 0,ctx.current^.config^.color.top, msg); 
        scr.show;
        while true do begin
                scrui.editstr(event^, length(msg) + 1, 0, ctx.current^.config^.color.top, searchStr, 32, 64);
                if event^.etype = KEYBOARD then begin
                        if event^.scancode = SCAN_ESC then begin accepted := false; break; end;
                        if event^.scancode = SCAN_ENTER then begin accepted := true; break; end;
                end else if event^.etype <> MOUSE_MOVE then begin accepted := false; break; end;
        end;
        if length(searchStr) = 0 then accepted := false;
        if accepted and replacing then begin
                msg := ' Replace with :';
                scr.cln(0, 0, ctx.current^.config^.color.top);
                scr.print(0, 0, ctx.current^.config^.color.top, msg);
                while true do begin
                        scrui.editstr(event^, length(msg) + 1, 0, ctx.current^.config^.color.top, replaceStr, 32, 64);
                        if event^.etype = KEYBOARD then begin
                                if event^.scancode = SCAN_ESC then begin accepted := false; break; end;
                                if event^.scancode = SCAN_ENTER then begin break; end;
                        end else if event^.etype <> MOUSE_MOVE then begin accepted := false; break; end;
                end;
        end;
        if accepted and (not single_line_search_text(searchStr) or
           (replacing and not single_line_search_text(replaceStr))) then begin
                handle_error(ctx,1016); accepted:=false;
        end;
        if accepted then begin
                ctx.search := searchStr;
                ctx.searchCaseSens := searchCaseSens;
                if replacing then ctx.replace := replaceStr;
                r := find_again(ctx,replacing);
        end;
        start_find := r;
end;

function hk_start_find(var ctx:TEditorContext; event:PEvent):integer;
begin
        hk_start_find:=start_find(ctx,event,false);
end;

function hk_start_replace(var ctx:TEditorContext; event:PEvent):integer;
begin
        hk_start_replace:=start_find(ctx,event,true);
end;

function hk_help(var ctx:TEditorContext; event:PEvent):integer;
begin
        with ctx do dwed_help(help_topic_id, 
                        config.color.help_menu,
                        config.color.help_menu_sel,
                        config.color.help,
                        config.color.help_hl);
        kbd_reset;
        hk_help := SCRU_FULL;
end;

function hk_nextwin(var ctx:TEditorContext; event:PEvent):integer;
var error:integer;
begin
        hk_nextwin:=SCRU_FULL;
        if not try_commit(ctx,error) then begin handle_error(ctx,error); exit end;
        with ctx do begin
                current := current^.next;
                if current = nil then current := all;
        end;
        hk_nextwin := SCRU_FULL;
end;

function hk_winlist(var ctx:TEditorContext; event:PEvent):integer;
var error:integer;
begin
        hk_winlist:=SCRU_FULL;
        if not try_commit(ctx,error) then begin handle_error(ctx,error); exit end;
        go_win_list(ctx);
        hk_winlist := SCRU_FULL;
end;

function hk_cb_save(var ctx:TEditorContext; event:PEvent):integer;
var     fname      : string;
        msg        : string;
        start_save : boolean;
        errCode    : integer;
begin
        commit(ctx);
        hk_cb_save:=SCRU_FULL;
        if not pending_save_dialog(ctx,false) then exit;
        fname := '';
        msg := ' Save clipboard to file :';
        scr.cln(0, 0, ctx.current^.config^.color.top);
        scr.print(0, 0, ctx.current^.config^.color.top, msg);
        while true do begin
                scr.show;
                scrui.editstr(event^, length(msg) + 1, 0, ctx.current^.config^.color.top, fname, 32, 255);
                if event^.etype = KEYBOARD then begin
                if event^.scancode = SCAN_ESC then begin start_save := false; break; end;
                if event^.scancode = SCAN_ENTER then begin start_save := true; break; end;
                end else if event^.etype <> MOUSE_MOVE then begin start_save := false; break; end;
        end;
        if start_save then begin
                errCode := save_clipboard(ctx, fname);
                if errCode <> 0 then handle_error(ctx, errCode);
                start_save:=pending_save_dialog(ctx,false);
        end;
        hk_cb_save := SCRU_CLINE;
end;

function hk_cb_load(var ctx:TEditorContext; event:PEvent):integer;
var     fname, msg : string;
        start_load : boolean;
        errCode    : integer;
begin
        commit(ctx);
        fname := '';
        msg := ' Load clipboard from file :';
        scr.cln(0, 0, ctx.current^.config^.color.top);
        scr.print(0, 0, ctx.current^.config^.color.top, msg);
        while true do begin
                scr.show;
                scrui.editstr(event^, length(msg) + 1, 0, ctx.current^.config^.color.top, fname, 32, 255);
                if event^.etype = KEYBOARD then begin
                        if event^.scancode = SCAN_ESC then begin start_load := false; break; end;
                        if event^.scancode = SCAN_ENTER then begin start_load := true; break; end;
                end else if event^.etype <> MOUSE_MOVE then begin start_load := false; break; end;
        end;
        errCode := 0;
        if start_load then errCode:=load_clipboard(ctx, fname);
        if errCode <> 0 then handle_error(ctx, errCode);
        hk_cb_load := SCRU_CLINE;
end;

function hk_change_hl(var ctx:TEditorContext; event:PEvent):integer;
begin
        dwedhl.change_hl(ctx.current^.st, ctx.config.color.menu, ctx.config.color.menu_sel);
        hk_change_hl := SCRU_FULL;
end;

function hk_addons(var ctx:TEditorContext; event:PEvent):integer;
begin
        commit(ctx);
        addons_window(ctx);
        hk_addons := SCRU_FULL;
end;

function hk_close(var ctx:TEditorContext; event:PEvent):integer;
var canclose:boolean; r,next,prev:PFileContext; res:integer;
begin
        res:=SCRU_FULL;
        canclose:=may_close_document(ctx);
        if canclose and (ctx.all=ctx.current) and (ctx.current^.next=nil) then
                canclose:=pending_save_dialog(ctx,true);
        if canclose then begin
                next := ctx.current^.next;
                prev := nil;
                r := ctx.all;
                while r <> nil do begin
                        if r^.next = ctx.current then begin
                                prev := r;
                                break;
                        end;
                        r := r^.next;
                end;
                r := ctx.current;
                strs.free(r^.rline);
                undo_done(r^.history);
                if r^.recovery<>nil then FreeMem(r^.recovery,sizeof(TRecoveryOrigin));
                freemem(r, sizeof(TFileContext));
                if prev <> nil then prev^.next := next else ctx.all := next;
                if next = nil then next := ctx.all;
                ctx.current := next;
                if ctx.all = nil then res := SCRU_QUIT else load_ed(ctx);
        end;
        hk_close := res;
end;

function hk_load(var ctx:TEditorContext; event:PEvent):integer;
var     r, errCode : integer;
        msg        : string;
        fname      : string;
        start_load : boolean;
begin
        hk_load:=SCRU_FULL;
        if not try_commit(ctx,errCode) then begin handle_error(ctx,errCode); exit end;
        r := SCRU_CLINE;
        fname := '';
        msg := ' Load file :';
        scr.cln(0, 0, ctx.current^.config^.color.top);
        scr.print(0, 0, ctx.current^.config^.color.top, msg);
        while true do begin
                scr.show;
                scrui.editstr(event^, length(msg) + 1, 0, ctx.current^.config^.color.top, fname, 32, 255);
                with event^ do begin
                        if etype = KEYBOARD then begin
                                if scancode = SCAN_ESC then begin start_load := false; break; end;
                                if scancode = SCAN_ENTER then begin start_load := true; break; end;
                        end else if etype <> MOUSE_MOVE then begin start_load := false; break; end;
                end;
        end;
        if start_load then begin
                load_file(ctx, fname, errCode, @load_file_progress);
                if errCode <> 0 then handle_error(ctx, errCode);
                r := SCRU_FULL;
        end;
        hk_load := r;
end;

function hk_asciitbl(var ctx:TEditorContext; event:PEvent):integer;
begin
        ascii_table(ctx);
        hk_asciitbl := SCRU_FULL;
end;

function hk_calc(var ctx:TEditorContext; event:PEvent):integer;
begin
        calculator(ctx);
        hk_calc := SCRU_FULL;
end;

function hk_fast_jmp(var ctx:TEditorContext; event:PEvent):integer;
var     fjl  : pfast_jmp_list;
begin
        fjl := create_fast_jmp_list(ctx);
        if fjl <> nil then begin
                hk_fast_jmp := fast_jmp(ctx, fjl);
        end else hk_fast_jmp := SCRU_NONE;
end;

function hk_userdef(var ctx:TEditorContext; event:PEvent):integer;
var     cmd        : string;
        r, errCode : integer;
        can_run    : boolean;
        srcctx     : PFileContext;
begin
        cmd := '';
        r := SCRU_NONE;
        can_run := true;
        case event^.scancode of
        SCAN_F5: cmd := ctx.config.udef_f5;
        SCAN_F8: cmd := ctx.config.udef_f8;
        SCAN_F9: cmd := ctx.config.udef_f9;
        end;
        cmd := trim(cmd);
        if length(cmd) = 0 then can_run := false;

        if can_run then begin
                srcctx := ctx.current;
                ctx.current := ctx.all;
                while (ctx.current <> nil) do begin
                        if not try_commit(ctx,errCode) then begin
                                handle_error(ctx,errCode); hk_userdef:=SCRU_FULL; exit;
                        end;
                        if ctx.current^.chg then begin
                                scr.cln(0, 0, ctx.config.color.top);
                                scr.printhl(1, 0,
                                        ctx.config.color.top,
                                        ctx.config.color.top_hl,
                                        'You have ~unsaved~ file "~' + ctx.current^.sfname + '~"'
                                        );
                                scr.show;
                                can_run := false;
                                break;
                        end;
                        ctx.current := ctx.current^.next;
                end;
                ctx.current := srcctx;
        end;

        if can_run then can_run:=pending_save_dialog(ctx,true);
        if can_run then begin
                errCode:=store_session(ctx);
                if errCode<>0 then begin
                        handle_error(ctx,errCode); can_run:=false; r:=SCRU_FULL;
                end else if save_pending_files(ctx.session_save) then
                        can_run:=pending_save_dialog(ctx,true);
        end;

        if can_run then begin
                while (ctx.all <> nil) do begin
                        strs.free(ctx.all^.rline);
                        ctx.all^.rline := nil;
                        ctx.all^.cline := nil;
                        srcctx := ctx.all;
                        ctx.all := ctx.all^.next;
                        undo_done(srcctx^.history);
                        if srcctx^.recovery<>nil then FreeMem(srcctx^.recovery,sizeof(TRecoveryOrigin));
                        freemem(srcctx, sizeof(TFileContext));
                end;
                ctx.current := nil;
        end;

        if can_run then begin
                set_exec_cmd(cmd);
                ctx.exit_code := EXEC_USER_CMD;
        end;
        if can_run then r := SCRU_QUIT;
        hk_userdef := r;
end;

function hk_move_line_up(var ctx:TEditorContext; event:PEvent):integer;
var     r       : integer;
        s1, s2  : string;
begin
        r := SCRU_NONE;
        if not strs.is_first(ctx.current^.cline) then begin
                commit(ctx);
                strs.get(strs.go_prev(ctx.current^.cline), s1);
                strs.get(ctx.current^.cline, s2);
                ctx.current^.cline := strs.put(ctx.current^.cline, s1);
                ctx.current^.cline := strs.go_prev(ctx.current^.cline);
                ctx.current^.cline := strs.put(ctx.current^.cline, s2);
                if strs.is_first(ctx.current^.cline) then ctx.current^.rline := ctx.current^.cline;
                if ctx.current^.scry <> 0 then dec(ctx.current^.scry);
                ctx.current^.chg := true;
                r := SCRU_FULL;
                load_ed(ctx);
        end;
        hk_move_line_up := r;
end;

function hk_move_line_down(var ctx:TEditorContext; event:PEvent):integer;
var     r      : integer;
        s1, s2 : string;
begin
        r := SCRU_NONE;
        if not strs.is_last(ctx.current^.cline) then begin
                commit(ctx);
                strs.get(ctx.current^.cline, s1);
                strs.get(strs.go_next(ctx.current^.cline), s2);
                ctx.current^.cline := strs.put(ctx.current^.cline, s2);
                if strs.is_first(ctx.current^.cline) then ctx.current^.rline := ctx.current^.cline;
                ctx.current^.cline := strs.go_next(ctx.current^.cline);
                ctx.current^.cline := strs.put(ctx.current^.cline, s1);
                if ctx.current^.scry <> ctx.config.height - 2 then inc(ctx.current^.scry);
                ctx.current^.chg := true;
                load_ed(ctx);
                r := SCRU_FULL;
        end;
        hk_move_line_down := r;
end;

function hk_undo(var ctx:TEditorContext; event:PEvent):integer;
begin hk_undo:=replay_edit(ctx,false) end;
function hk_redo(var ctx:TEditorContext; event:PEvent):integer;
begin hk_redo:=replay_edit(ctx,true) end;

{ Match the near declarations; callbacks above intentionally remain far. }
{$F-}
function command_for(proc:pointer; var e:TEvent):TEditorCommand;
begin
        command_for:=CMD_NONE;
        if proc=@hk_undo then command_for:=CMD_UNDO;
        if proc=@hk_redo then command_for:=CMD_REDO;
        if proc=@hk_load then command_for:=CMD_OPEN;
        if proc=@hk_save_as then command_for:=CMD_SAVE_AS;
        if proc=@hk_close then command_for:=CMD_CLOSE;
        if proc=@hk_esc then command_for:=CMD_EXIT;
        if proc=@hk_cb_cut then command_for:=CMD_CUT;
        if proc=@hk_cb_copy then command_for:=CMD_COPY;
        if proc=@hk_cb_paste then command_for:=CMD_PASTE;
        if proc=@hk_find_again then command_for:=CMD_FIND_NEXT;
        if proc=@hk_goto_line then command_for:=CMD_GOTO;
        if proc=@hk_change_hl then command_for:=CMD_HIGHLIGHT;
        if proc=@hk_ins then command_for:=CMD_INSERT_MODE;
        if proc=@hk_help then command_for:=CMD_HELP;
        if proc=@hk_winlist then command_for:=CMD_WINDOWS;
        if proc=@hk_nextwin then command_for:=CMD_NEXT_WINDOW;
        if proc=@hk_save then begin
                if e.ctrl_keys and key_shift<>0 then command_for:=CMD_SAVE_ALL
                else command_for:=CMD_SAVE;
        end;
        if proc=@hk_start_replace then begin
                if e.ctrl_keys and key_shift<>0 then command_for:=CMD_REPLACE_CASE
                else command_for:=CMD_REPLACE;
        end;
        if proc=@hk_start_find then begin
                if e.ctrl_keys and key_shift<>0 then command_for:=CMD_FIND_CASE
                else command_for:=CMD_FIND;
        end;
end;

function run_action(var ctx:TEditorContext; var e:TEvent; command:TEditorCommand;
                    callback:pointer; reset_selection:boolean):integer;
var record_edit:boolean; r:integer; action:TEventProc;
begin
        record_edit:=not (command in [CMD_NEW,CMD_OPEN,CMD_SAVE,CMD_SAVE_AS,
                CMD_SAVE_ALL,CMD_CLOSE,CMD_EXIT,CMD_WINDOWS,CMD_NEXT_WINDOW,CMD_UNDO,CMD_REDO]);
        if callback=@hk_userdef then record_edit:=false;
        if record_edit then record_edit:=start_edit(ctx);
        if (not record_edit) or (setjmp(transaction_jump)=0) then begin
                r:=SCRU_NONE;
                if command<>CMD_NONE then r:=execute_command(ctx,command)
                else if callback<>nil then begin action:=TEventProc(callback); r:=action(ctx,@e) end;
                if r=SCRU_FAILED then begin
                        if record_edit then transaction_cancel;
                        run_action:=r; exit;
                end;
                if (r<>SCRU_QUIT) and (command=CMD_NONE) and reset_selection and
                   ctx.current^.editor.selection then begin
                        ctx.current^.editor.selection:=false; r:=SCRU_FULL;
                end;
                if record_edit then finish_edit(ctx);
        end else begin
                cancel_edit(ctx); r:=SCRU_FAILED;
        end;
        run_action:=r;
end;

function execute_command(var ctx:TEditorContext; command:TEditorCommand):integer;
var e:TEvent; r,error:integer;
begin
        { Adapt logical options to existing callbacks; never enqueue keystrokes. }
        fillchar(e,sizeof(e),0); e.etype:=KEYBOARD;
        r:=SCRU_NONE;
        case command of
        CMD_UNDO:r:=hk_undo(ctx,@e);
        CMD_REDO:r:=hk_redo(ctx,@e);
        CMD_NEW:begin
                if try_commit(ctx,error) then error:=new_file(ctx,'');
                if error<>0 then handle_error(ctx,error); r:=SCRU_FULL end;
        CMD_SAVE:r:=hk_save(ctx,@e);
        CMD_SAVE_ALL:begin e.ctrl_keys:=key_shift; r:=hk_save(ctx,@e) end;
        CMD_FIND:r:=hk_start_find(ctx,@e);
        CMD_REPLACE:r:=hk_start_replace(ctx,@e);
        CMD_REPLACE_CASE:begin e.ctrl_keys:=key_shift; r:=hk_start_replace(ctx,@e) end;
        CMD_FIND_CASE:begin e.ctrl_keys:=key_shift; r:=hk_start_find(ctx,@e) end;
        CMD_OPEN:r:=hk_load(ctx,@e);
        CMD_SAVE_AS:r:=hk_save_as(ctx,@e);
        CMD_CLOSE:r:=hk_close(ctx,@e);
        CMD_EXIT:r:=hk_esc(ctx,@e);
        CMD_CUT:r:=hk_cb_cut(ctx,@e);
        CMD_COPY:r:=hk_cb_copy(ctx,@e);
        CMD_PASTE:r:=hk_cb_paste(ctx,@e);
        CMD_FIND_NEXT:r:=hk_find_again(ctx,@e);
        CMD_GOTO:r:=hk_goto_line(ctx,@e);
        CMD_HIGHLIGHT:r:=hk_change_hl(ctx,@e);
        CMD_INSERT_MODE:r:=hk_ins(ctx,@e);
        CMD_HELP:r:=hk_help(ctx,@e);
        CMD_WINDOWS:r:=hk_winlist(ctx,@e);
        CMD_NEXT_WINDOW:r:=hk_nextwin(ctx,@e);
        CMD_ABOUT:begin
                if scr.push then begin
                scrui.msg_box(ctx.config.color.menu,'About','DWED - MS-DOS EDIT project','[ OK ]');
                scr.show;
                repeat wait_event(e) until (e.etype=KEYBOARD) and
                        (e.scancode in [SCAN_ENTER,SCAN_ESC]);
                scr.pop;
                end; r:=SCRU_FULL;
        end;
        end;
        if command=CMD_GOTO then
                if ctx.current^.editor.selection then begin
                        ctx.current^.editor.selection:=false; r:=SCRU_FULL;
                end;
        if (command in [CMD_OPEN,CMD_FIND,CMD_FIND_CASE,CMD_REPLACE,CMD_REPLACE_CASE,CMD_GOTO,CMD_HIGHLIGHT,CMD_HELP])
           and (r<>SCRU_QUIT) then r:=SCRU_FULL;
        execute_command:=r;
end;

begin
        reg_handler(SCAN_ESC, false, false, false, false, @hk_esc);
        reg_handler(SCAN_A, true, false, true, false, @hk_asciitbl);
        reg_handler(SCAN_C, true, false, true, false, @hk_calc);
        reg_handler(SCAN_H, true, false, true, false, @hk_change_hl);
        reg_handler(SCAN_SHIFT_F2, false, true, false, false, @hk_save_as);

        reg_handler(SCAN_CTRL_PGUP, true, true, false, true, @hk_move_line_up);
        reg_handler(SCAN_CTRL_PGDN, true, true, false, true, @hk_move_line_down);
        reg_handler(SCAN_CTRL_UP, true, true, false, true, @hk_move_line_up);
        reg_handler(SCAN_CTRL_DOWN, true, true, false, true, @hk_move_line_down);

        reg_handler(SCAN_F1, false, false, false, false, @hk_help);
        reg_handler(SCAN_F2, false, false, false, false, @hk_save);
        reg_handler(SCAN_F3, false, false, false, false, @hk_load);
        reg_handler(SCAN_F5, false, false, false, false, @hk_userdef);
        reg_handler(SCAN_F6, false, false, false, false, @hk_nextwin);
        reg_handler(SCAN_F7, false, false, false, true, @hk_start_replace);
        reg_handler(SCAN_F8, false, false, false, false, @hk_userdef);
        reg_handler(SCAN_F9, false, false, false, false, @hk_userdef);
        reg_handler(SCAN_F12, false, false, false, false, @hk_addons);

        reg_handler(SCAN_ALT_F2, false, false, true, false, @hk_cb_save);
        reg_handler(SCAN_ALT_F3, false, false, true, false, @hk_cb_load);
        reg_handler(SCAN_ALT_F4, false, false, true, false, @hk_close);
        reg_handler(SCAN_ALT_F5, false, false, true, false, @hk_dos_screen);
        reg_handler(SCAN_ALT_F6, false, false, true, false, @hk_winlist);
        reg_handler(SCAN_ALT_F10, false, false, true, false, @hk_addons);

        reg_handler(SCAN_CTRL_LEFT, true, false, false, true, @hk_word_left);
        reg_handler(SCAN_CTRL_RIGHT, true, false, false, true, @hk_word_right);

        reg_handler(SCAN_CTRL_LEFT, true, true, false, false, @hk_word_sleft);
        reg_handler(SCAN_CTRL_RIGHT, true, true, false, false, @hk_word_sright);

        reg_handler(SCAN_TAB, false, false, false, false, @hk_tab);
        reg_handler(SCAN_TAB, false, true, false, false, @hk_shift_tab);

        reg_handler(SCAN_UP, false, true, false, false, @hk_sup);
        reg_handler(SCAN_DOWN, false, true, false, false, @hk_sdown);
        reg_handler(SCAN_LEFT, false, true, false, false, @hk_sleft);
        reg_handler(SCAN_RIGHT, false, true, false, false, @hk_sright);
        reg_handler(SCAN_PGUP, false, true, false, false, @hk_spgup);
        reg_handler(SCAN_PGDN, false, true, false, false, @hk_spgdown);
        reg_handler(SCAN_HOME, false, true, false, false, @hk_shome);
        reg_handler(SCAN_END, false, true, false, false, @hk_send);

        reg_handler(SCAN_UP, false, false, false, true, @hk_up);
        reg_handler(SCAN_DOWN, false, false, false, true, @hk_down);
        reg_handler(SCAN_LEFT, false, false, false, true, @hk_left);
        reg_handler(SCAN_RIGHT, false, false, false, true, @hk_right);
        reg_handler(SCAN_PGUP, false, false, false, true, @hk_pgup);
        reg_handler(SCAN_PGDN, false, false, false, true, @hk_pgdown);
        reg_handler(SCAN_HOME, false, false, false, true, @hk_home);
        reg_handler(SCAN_END, false, false, false, true, @hk_end);
        reg_handler(SCAN_CTRL_HOME, true, false, false, true, @hk_file_begin);
        reg_handler(SCAN_CTRL_END, true, false, false, true, @hk_file_end);

        reg_handler(SCAN_DEL, false, false, false, false, @hk_del);
        reg_handler(SCAN_BS, false, false, false, false, @hk_bs);
        reg_handler(SCAN_ENTER, false, false, false, false, @hk_enter);

        reg_handler(SCAN_S, true, false, false, true, @hk_save);
        reg_handler(SCAN_S, true, true, false, true, @hk_save);
        reg_handler(SCAN_INS, false, false, false, false, @hk_ins);

        reg_handler(SCAN_X, true, false, false, false, @hk_cb_cut);
        reg_handler(SCAN_C, true, false, false, false, @hk_cb_copy);
        reg_handler(SCAN_V, true, false, false, false, @hk_cb_paste);

        reg_handler(SCAN_Z, true, false, false, false, @hk_undo);
        reg_handler(SCAN_Z, true, true, false, false, @hk_redo);
        reg_handler(SCAN_Y, true, false, false, false, @hk_cb_cutline);
        reg_handler(SCAN_U, true, false, false, false, @hk_cb_paste);

        reg_handler(SCAN_O, true, false, false, true, @hk_fast_jmp);

        reg_handler(SCAN_L, true, false, false, true, @hk_goto_line);
        reg_handler(SCAN_F, true, false, false, true, @hk_start_find);
        reg_handler(SCAN_F, true, true, false, true, @hk_start_find);
        reg_handler(SCAN_K, true, false, false, true, @hk_find_again);
        reg_handler(SCAN_R, true, false, false, true, @hk_start_replace);
        reg_handler(SCAN_R, true, true, false, true, @hk_start_replace);

        reg_handler(SCAN_INS, false, true, false, false, @hk_cb_paste);
        reg_handler(SCAN_DEL, false, true, false, false, @hk_cb_cut);
end.
