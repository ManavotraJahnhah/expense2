'use client';

import { useState, useEffect, useCallback } from 'react';
import { useParams } from 'next/navigation';
import { supabase } from '@/lib/supabase';
import { useHouseholdRole } from '@/lib/household-context';
import type { Member } from '@/lib/types';
import { MEMBER_COLORS } from '@/lib/types';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@/components/ui/select';
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
  DialogFooter,
} from '@/components/ui/dialog';
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from '@/components/ui/alert-dialog';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Plus, Pencil, Trash2, Users, Loader as Loader2 } from 'lucide-react';
import { cn } from '@/lib/utils';

interface AccessRequest {
  request_id: string;
  email: string;
  requested_at: string;
}

interface HouseholdAccount {
  user_id: string;
  email: string;
  role: string;
  member_id: string | null;
  member_name: string | null;
}

function MemberInitials({ name, color }: { name: string; color: string }) {
  const initials = name
    .split(' ')
    .map((w) => w[0])
    .join('')
    .slice(0, 2)
    .toUpperCase();
  return (
    <div
      className="w-12 h-12 rounded-full flex items-center justify-center text-white text-base font-bold shrink-0"
      style={{ backgroundColor: color }}
    >
      {initials}
    </div>
  );
}

export default function MembersPage() {
  const params = useParams();
  const householdId = params.id as string;
  const isAdmin = useHouseholdRole() === 'admin';

  const [members, setMembers] = useState<Member[]>([]);
  const [accessRequests, setAccessRequests] = useState<AccessRequest[]>([]);
  const [householdAccounts, setHouseholdAccounts] = useState<HouseholdAccount[]>([]);
  const [linkedMemberIds, setLinkedMemberIds] = useState<string[]>([]);
  const [pageError, setPageError] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [showAdd, setShowAdd] = useState(false);
  const [linkingTarget, setLinkingTarget] = useState<
    | { kind: 'request'; request_id: string; email: string }
    | { kind: 'account'; user_id: string; email: string }
    | null
  >(null);
  const [selectedMemberId, setSelectedMemberId] = useState('create');
  const [newMemberName, setNewMemberName] = useState('');
  const [newMemberColor, setNewMemberColor] = useState(MEMBER_COLORS[0]);
  const [responding, setResponding] = useState(false);
  const [editMember, setEditMember] = useState<Member | null>(null);
  const [deleteId, setDeleteId] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);
  const [form, setForm] = useState({ name: '', color: MEMBER_COLORS[0] });

  const load = useCallback(async () => {
    setLoading(true);
    setPageError(null);
    const { data, error } = await supabase
      .from('members')
      .select('*')
      .eq('household_id', householdId)
      .order('created_at');
    if (error) setPageError(error.message);
    setMembers(data ?? []);
    if (isAdmin) {
      const { data: linkedMemberships, error: linkedError } = await supabase
        .from('household_members')
        .select('member_id')
        .eq('household_id', householdId)
        .not('member_id', 'is', null);
      if (linkedError) setPageError(linkedError.message);
      setLinkedMemberIds(
        (linkedMemberships ?? [])
          .map((membership) => membership.member_id)
          .filter((memberId): memberId is string => Boolean(memberId)),
      );

      const { data: requests, error: requestsError } = await supabase.rpc(
        'get_household_access_requests',
        { p_household_id: householdId },
      );
      if (requestsError) setPageError(requestsError.message);
      setAccessRequests(requests ?? []);

      const { data: accounts, error: accountsError } = await supabase.rpc(
        'get_household_user_links',
        { p_household_id: householdId },
      );
      if (accountsError) setPageError(accountsError.message);
      setHouseholdAccounts(accounts ?? []);
    }
    setLoading(false);
  }, [householdId, isAdmin]);

  useEffect(() => {
    load();
  }, [load]);

  function openAdd() {
    setForm({ name: '', color: MEMBER_COLORS[members.length % MEMBER_COLORS.length] });
    setEditMember(null);
    setShowAdd(true);
  }

  function openEdit(m: Member) {
    setForm({ name: m.name, color: m.color });
    setEditMember(m);
    setShowAdd(true);
  }

  async function save() {
    if (!form.name.trim()) return;
    setSaving(true);

    if (editMember) {
      await supabase
        .from('members')
        .update({ name: form.name.trim(), color: form.color })
        .eq('id', editMember.id);
    } else {
      await supabase.from('members').insert({
        household_id: householdId,
        name: form.name.trim(),
        color: form.color,
      });
    }

    setSaving(false);
    setShowAdd(false);
    load();
  }

  async function deleteMember() {
    if (!deleteId) return;
    await supabase.from('members').delete().eq('id', deleteId);
    setDeleteId(null);
    load();
  }

  async function respondToAccessRequest(requestId: string, approve: boolean) {
    setResponding(true);
    setPageError(null);
    const { error } = await supabase.rpc('respond_to_household_access', {
      p_request_id: requestId,
      p_approve: approve,
      p_member_id: approve && selectedMemberId !== 'create' ? selectedMemberId : null,
      p_member_name: approve && selectedMemberId === 'create' ? newMemberName.trim() : null,
      p_member_color: approve && selectedMemberId === 'create' ? newMemberColor : null,
    });
    if (error) {
      setPageError(error.message);
      setResponding(false);
      return;
    }
    setResponding(false);
    await load();
  }

  function openMemberLink(target:
    | { kind: 'request'; request_id: string; email: string }
    | { kind: 'account'; user_id: string; email: string }
  ) {
    setLinkingTarget(target);
    setSelectedMemberId('create');
    setNewMemberName(target.email.split('@')[0]);
    setNewMemberColor(MEMBER_COLORS[members.length % MEMBER_COLORS.length]);
  }

  async function confirmMemberLink() {
    if (!linkingTarget) return;
    setResponding(true);
    setPageError(null);

    const memberId = selectedMemberId === 'create' ? null : selectedMemberId;
    const memberName = selectedMemberId === 'create' ? newMemberName.trim() : null;
    const memberColor = selectedMemberId === 'create' ? newMemberColor : null;
    const result =
      linkingTarget.kind === 'request'
        ? await supabase.rpc('respond_to_household_access', {
            p_request_id: linkingTarget.request_id,
            p_approve: true,
            p_member_id: memberId,
            p_member_name: memberName,
            p_member_color: memberColor,
          })
        : await supabase.rpc('link_household_user_to_member', {
            p_household_id: householdId,
            p_user_id: linkingTarget.user_id,
            p_member_id: memberId,
            p_member_name: memberName,
            p_member_color: memberColor,
          });

    if (result.error) {
      setPageError(result.error.message);
      setResponding(false);
      return;
    }

    setLinkingTarget(null);
    setResponding(false);
    await load();
  }

  return (
    <div className="p-6 max-w-4xl mx-auto">
      <div className="flex items-center justify-between mb-6">
        <div>
          <h1 className="text-2xl font-bold text-foreground">Members</h1>
          <p className="text-sm text-muted-foreground mt-0.5">
            {members.length} member{members.length !== 1 ? 's' : ''} in this household
          </p>
        </div>
        <Button onClick={openAdd} className="gap-2">
          <Plus className="w-4 h-4" />
          Add Member
        </Button>
      </div>

      {pageError && <p className="mb-4 text-sm text-destructive">{pageError}</p>}

      {isAdmin && accessRequests.length > 0 && (
        <Card className="mb-6">
          <CardHeader>
            <CardTitle className="text-sm">Household access requests</CardTitle>
          </CardHeader>
          <CardContent className="space-y-3">
            {accessRequests.map((request) => (
              <div key={request.request_id} className="flex items-center gap-3">
                <div className="flex-1 min-w-0">
                  <p className="text-sm font-medium truncate">{request.email}</p>
                  <p className="text-xs text-muted-foreground">
                    Requested {new Date(request.requested_at).toLocaleDateString()}
                  </p>
                </div>
                <Button
                  size="sm"
                  onClick={() =>
                    openMemberLink({
                      kind: 'request',
                      request_id: request.request_id,
                      email: request.email,
                    })
                  }
                >
                  Approve
                </Button>
                <Button
                  size="sm"
                  variant="outline"
                  onClick={() => respondToAccessRequest(request.request_id, false)}
                >
                  Deny
                </Button>
              </div>
            ))}
          </CardContent>
        </Card>
      )}

      {isAdmin && (
        <Card className="mb-6">
          <CardHeader>
            <CardTitle className="text-sm">Household app accounts</CardTitle>
          </CardHeader>
          <CardContent className="space-y-3">
            {householdAccounts.length === 0 ? (
              <p className="text-sm text-muted-foreground">No app accounts have access yet.</p>
            ) : (
              householdAccounts.map((account) => (
                <div
                  key={account.user_id}
                  className="flex flex-col gap-2 sm:flex-row sm:items-center"
                >
                  <div className="flex-1 min-w-0">
                    <p className="text-sm font-medium truncate">{account.email}</p>
                    <p className="text-xs text-muted-foreground">
                      {account.member_name
                        ? `Linked to expense member: ${account.member_name}`
                        : 'No expense member linked'}
                    </p>
                  </div>
                  {!account.member_id && (
                    <Button
                      size="sm"
                      variant="outline"
                      onClick={() =>
                        openMemberLink({
                          kind: 'account',
                          user_id: account.user_id,
                          email: account.email,
                        })
                      }
                    >
                      Link member
                    </Button>
                  )}
                </div>
              ))
            )}
          </CardContent>
        </Card>
      )}

      {loading ? (
        <div className="flex justify-center py-16">
          <Loader2 className="w-6 h-6 animate-spin text-muted-foreground" />
        </div>
      ) : members.length === 0 ? (
        <div className="flex flex-col items-center justify-center py-24 text-center">
          <div className="w-16 h-16 rounded-2xl bg-muted flex items-center justify-center mb-4">
            <Users className="w-8 h-8 text-muted-foreground" />
          </div>
          <h4 className="text-lg font-semibold text-foreground mb-2">No members yet</h4>
          <p className="text-muted-foreground mb-6 max-w-sm">
            Add the people who share this household to start tracking expenses.
          </p>
          <Button onClick={openAdd} className="gap-2">
            <Plus className="w-4 h-4" />
            Add First Member
          </Button>
        </div>
      ) : (
        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-4">
          {members.map((m) => (
            <Card key={m.id} className="group">
              <CardContent className="pt-5 pb-4">
                <div className="flex items-start gap-3">
                  <MemberInitials name={m.name} color={m.color} />
                  <div className="flex-1 min-w-0">
                    <p className="font-semibold text-foreground truncate">{m.name}</p>
                    <div
                      className="inline-flex items-center gap-1.5 mt-1.5 px-2 py-0.5 rounded-full text-xs text-white font-medium"
                      style={{ backgroundColor: m.color }}
                    >
                      <div className="w-1.5 h-1.5 rounded-full bg-white/60" />
                      Member
                    </div>
                    {linkedMemberIds.includes(m.id) && (
                      <p className="mt-1 text-xs text-muted-foreground">App account linked</p>
                    )}
                  </div>
                  <div className="flex items-center gap-1 opacity-0 group-hover:opacity-100 transition-opacity">
                    <Button
                      variant="ghost"
                      size="icon"
                      className="h-7 w-7"
                      onClick={() => openEdit(m)}
                    >
                      <Pencil className="w-3.5 h-3.5" />
                    </Button>
                    <Button
                      variant="ghost"
                      size="icon"
                      className="h-7 w-7 text-destructive hover:text-destructive"
                      onClick={() => setDeleteId(m.id)}
                    >
                      <Trash2 className="w-3.5 h-3.5" />
                    </Button>
                  </div>
                </div>
              </CardContent>
            </Card>
          ))}
        </div>
      )}

      {/* Add/Edit Modal */}
      <Dialog
        open={!!linkingTarget}
        onOpenChange={(open) => {
          if (!open && !responding) setLinkingTarget(null);
        }}
      >
        <DialogContent className="sm:max-w-md">
          <DialogHeader>
            <DialogTitle>
              {linkingTarget?.kind === 'request'
                ? 'Approve household access'
                : 'Link household account'}
            </DialogTitle>
            <DialogDescription>
              Link {linkingTarget?.email} to an existing expense member or create a new one. This
              member will be used for their transactions and balances.
            </DialogDescription>
          </DialogHeader>
          <div className="space-y-4 py-2">
            <div className="space-y-2">
              <Label>Expense member</Label>
              <Select value={selectedMemberId} onValueChange={setSelectedMemberId}>
                <SelectTrigger>
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="create">Create a new expense member</SelectItem>
                  {members
                    .filter((member) => !linkedMemberIds.includes(member.id))
                    .map((member) => (
                      <SelectItem key={member.id} value={member.id}>
                        {member.name}
                      </SelectItem>
                    ))}
                </SelectContent>
              </Select>
            </div>
            {selectedMemberId === 'create' && (
              <>
                <div className="space-y-2">
                  <Label htmlFor="access-member-name">New member name</Label>
                  <Input
                    id="access-member-name"
                    value={newMemberName}
                    onChange={(event) => setNewMemberName(event.target.value)}
                    autoFocus
                  />
                </div>
                <div className="space-y-2">
                  <Label>Member color</Label>
                  <div className="flex flex-wrap gap-2">
                    {MEMBER_COLORS.map((color) => (
                      <button
                        key={color}
                        type="button"
                        aria-label={`Select color ${color}`}
                        aria-pressed={newMemberColor === color}
                        onClick={() => setNewMemberColor(color)}
                        className={cn(
                          'w-7 h-7 rounded-full transition-all',
                          newMemberColor === color
                            ? 'ring-2 ring-ring ring-offset-2 ring-offset-background'
                            : 'hover:scale-105',
                        )}
                        style={{ backgroundColor: color }}
                      />
                    ))}
                  </div>
                </div>
              </>
            )}
          </div>
          <DialogFooter>
            <Button
              variant="outline"
              onClick={() => setLinkingTarget(null)}
              disabled={responding}
            >
              Cancel
            </Button>
            <Button
              onClick={confirmMemberLink}
              disabled={
                responding ||
                (selectedMemberId === 'create' && !newMemberName.trim())
              }
            >
              {responding
                ? 'Saving...'
                : linkingTarget?.kind === 'request'
                  ? 'Approve & link member'
                  : 'Link member'}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      <Dialog open={showAdd} onOpenChange={setShowAdd}>
        <DialogContent className="sm:max-w-md">
          <DialogHeader>
            <DialogTitle>{editMember ? 'Edit Member' : 'Add Member'}</DialogTitle>
          </DialogHeader>
          <div className="space-y-4 py-2">
            <div className="space-y-2">
              <Label>Name</Label>
              <Input
                placeholder="e.g. JAHNHAH"
                value={form.name}
                onChange={(e) => setForm((f) => ({ ...f, name: e.target.value }))}
                onKeyDown={(e) => e.key === 'Enter' && save()}
                autoFocus
              />
            </div>
            <div className="space-y-2">
              <Label>Color</Label>
              <div className="flex flex-wrap gap-2">
                {MEMBER_COLORS.map((color) => (
                  <button
                    key={color}
                    type="button"
                    onClick={() => setForm((f) => ({ ...f, color }))}
                    className={cn(
                      'w-8 h-8 rounded-full transition-all',
                      form.color === color
                        ? 'ring-2 ring-ring ring-offset-2 ring-offset-background scale-110'
                        : 'hover:scale-105'
                    )}
                    style={{ backgroundColor: color }}
                  />
                ))}
              </div>
              <div className="flex items-center gap-2 mt-2">
                <div
                  className="w-8 h-8 rounded-full flex items-center justify-center text-white text-xs font-bold"
                  style={{ backgroundColor: form.color }}
                >
                  {form.name ? form.name[0]?.toUpperCase() : '?'}
                </div>
                <span className="text-sm text-muted-foreground">Preview</span>
              </div>
            </div>
          </div>
          <DialogFooter>
            <Button variant="outline" onClick={() => setShowAdd(false)}>
              Cancel
            </Button>
            <Button onClick={save} disabled={saving || !form.name.trim()}>
              {saving ? 'Saving...' : editMember ? 'Save Changes' : 'Add Member'}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* Delete Confirmation */}
      <AlertDialog open={!!deleteId} onOpenChange={(o) => !o && setDeleteId(null)}>
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>Remove Member</AlertDialogTitle>
            <AlertDialogDescription>
              This will remove the member from the household. Existing transactions will not be
              affected but this member will no longer appear in new ones.
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel>Cancel</AlertDialogCancel>
            <AlertDialogAction
              onClick={deleteMember}
              className="bg-destructive text-destructive-foreground hover:bg-destructive/90"
            >
              Remove
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
  );
}
