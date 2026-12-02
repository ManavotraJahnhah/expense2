import { supabase } from '@/lib/supabase';
import type { Member, Settlement } from '@/lib/types';
import type { MemberBalance, SuggestedSettlement } from './dashboard.service';

export interface SettlementsData {
  members: Member[];
  settlements: Settlement[];
  // All aggregations computed by the database
  balances: MemberBalance[];
  suggestedSettlements: SuggestedSettlement[];
  // DB-level aggregates
  totalExpenses: number;
  totalSettled: number;
  totalOutstanding: number;
  resolutionProgress: number;
}

export const SettlementsService = {
  getSettlementsData: async (householdId: string): Promise<SettlementsData> => {
    const [
      membersRes,
      settlementsRes,
      balancesRes,
      suggestedRes,
      totalExpensesRes,
    ] = await Promise.all([
      supabase.from('members').select('*').eq('household_id', householdId).order('created_at'),
      supabase
        .from('settlements')
        .select('*')
        .eq('household_id', householdId)
        .order('date', { ascending: false }),
      supabase.rpc('get_member_balances',       { p_household_id: householdId }),
      supabase.rpc('get_suggested_settlements', { p_household_id: householdId }),
      supabase.rpc('get_total_expenses',        { p_household_id: householdId }),
    ]);

    const queryError = [
      membersRes.error,
      settlementsRes.error,
      balancesRes.error,
      suggestedRes.error,
      totalExpensesRes.error,
    ].find((responseError) => responseError);
    if (queryError) throw new Error(queryError.message);

    const settlements: Settlement[] = settlementsRes.data ?? [];

    const balances: MemberBalance[] = (balancesRes.data ?? []).map((r: Record<string, unknown>) => ({
      memberId:        r.member_id as string,
      name:            r.name as string,
      color:           r.color as string,
      totalPaid:       Number(r.total_paid),
      totalOwed:       Number(r.total_owed),
      totalReimbursed: Number(r.total_reimbursed),
      totalReceived:   Number(r.total_received),
      balance:         Number(r.balance),
    }));

    const suggestedSettlements: SuggestedSettlement[] = (suggestedRes.data ?? []).map((r: Record<string, unknown>) => ({
      fromMemberId: r.from_member_id as string,
      fromName:     r.from_name as string,
      toMemberId:   r.to_member_id as string,
      toName:       r.to_name as string,
      amount:       Number(r.amount),
    }));

    const totalExpenses = Number((totalExpensesRes.data as { sum: number } | null)?.sum ?? 0);
    const totalSettled  = settlements.reduce((s, r) => s + r.amount, 0);
    const totalOutstanding = suggestedSettlements.reduce((sum, settlement) => sum + settlement.amount, 0);
    const initialOutstanding = balances.reduce(
      (sum, balance) => sum + Math.max(balance.totalPaid - balance.totalOwed, 0),
      0,
    );
    const resolutionProgress = initialOutstanding > 0
      ? Math.min(
          100,
          Math.max(
            0,
            Math.round(((initialOutstanding - totalOutstanding) / initialOutstanding) * 1000) / 10,
          ),
        )
      : totalOutstanding > 0.01
        ? 0
        : balances.length > 0
          ? 100
          : 0;

    return {
      members:             membersRes.data ?? [],
      settlements,
      balances,
      suggestedSettlements,
      totalExpenses,
      totalSettled,
      totalOutstanding,
      resolutionProgress,
    };
  },

  recordSettlement: async (
    householdId: string,
    fromMemberId: string,
    toMemberId: string,
    amount: number,
    date: string,
    note: string,
  ) => {
    const { error } = await supabase.rpc('record_household_settlement', {
      p_household_id:   householdId,
      p_from_member_id: fromMemberId,
      p_to_member_id:   toMemberId,
      p_amount:         amount,
      p_date:           date,
      p_note:           note.trim(),
    });

    if (error) throw new Error(error.message);
  },

  deleteSettlement: async (id: string) => {
    const { error } = await supabase.from('settlements').delete().eq('id', id);
    if (error) throw new Error(error.message);
  },
};
