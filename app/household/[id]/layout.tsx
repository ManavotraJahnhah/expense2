'use client';

import { useState, useEffect } from 'react';
import { useParams, useRouter } from 'next/navigation';
import { supabase } from '@/lib/supabase';
import type { Household } from '@/lib/types';
import { HouseholdContext, HouseholdRoleContext, type HouseholdRole } from '@/lib/household-context';
import { Sidebar } from '@/components/layout/sidebar';
import { ThemeToggle } from '@/components/layout/theme-toggle';
import { Sheet, SheetContent } from '@/components/ui/sheet';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card';
import { Loader as Loader2, Menu, Layers } from 'lucide-react';

export default function HouseholdLayout({ children }: { children: React.ReactNode }) {
  const params = useParams();
  const router = useRouter();
  const [household, setHousehold] = useState<Household | null>(null);
  const [role, setRole] = useState<HouseholdRole | null>(null);
  const [requestStatus, setRequestStatus] = useState<string | null>(null);
  const [accessError, setAccessError] = useState<string | null>(null);
  const [requestingAccess, setRequestingAccess] = useState(false);
  const [loading, setLoading] = useState(true);
  const [mobileOpen, setMobileOpen] = useState(false);

  useEffect(() => {
    const { data: authListener } = supabase.auth.onAuthStateChange((_event, session) => {
      if (!session) router.replace('/login');
    });
    return () => authListener.subscription.unsubscribe();
  }, [router]);

  useEffect(() => {
    let active = true;
    async function load() {
      const { data: sessionData, error: sessionError } = await supabase.auth.getSession();
      if (!active) return;
      if (sessionError) {
        setAccessError(sessionError.message);
        setLoading(false);
        return;
      }
      if (!sessionData.session) {
        window.sessionStorage.setItem('auth:return-to', window.location.pathname);
        router.replace('/login');
        return;
      }

      const { error: claimError } = await supabase.rpc('claim_initial_household_admin');
      if (claimError) {
        setAccessError(claimError.message);
        setLoading(false);
        return;
      }

      const { data: membership, error: membershipError } = await supabase
        .from('household_members')
        .select('role')
        .eq('household_id', params.id as string)
        .eq('user_id', sessionData.session.user.id)
        .maybeSingle();

      if (membershipError) {
        setAccessError(membershipError.message);
        setLoading(false);
        return;
      }
      if (!membership) {
        const { data: request, error: requestError } = await supabase
          .from('household_access_requests')
          .select('status')
          .eq('household_id', params.id as string)
          .eq('user_id', sessionData.session.user.id)
          .maybeSingle();
        if (!active) return;
        if (requestError) setAccessError(requestError.message);
        setRequestStatus(request?.status ?? null);
        setLoading(false);
        return;
      }

      const { data, error: householdError } = await supabase
        .from('households')
        .select('*')
        .eq('id', params.id as string)
        .maybeSingle();

      if (!active) return;
      if (householdError) {
        setAccessError(householdError.message);
        setLoading(false);
        return;
      }
      if (!data) {
        router.push('/');
        return;
      }
      setRole(membership.role as HouseholdRole);
      setHousehold(data);
      setLoading(false);
    }
    load();
    return () => {
      active = false;
    };
  }, [params.id, router]);

  async function requestAccess() {
    setRequestingAccess(true);
    setAccessError(null);
    const { error } = await supabase.rpc('request_household_access', {
      p_household_id: params.id as string,
    });
    if (error) {
      setAccessError(error.message);
    } else {
      setRequestStatus('pending');
    }
    setRequestingAccess(false);
  }

  if (loading) {
    return (
      <div className="min-h-screen flex items-center justify-center bg-background">
        <Loader2 className="w-6 h-6 animate-spin text-muted-foreground" />
      </div>
    );
  }

  if (!household || !role) {
    return (
      <div className="min-h-screen flex items-center justify-center bg-background p-4">
        <Card className="w-full max-w-md">
          <CardHeader>
            <CardTitle>Household access</CardTitle>
            <CardDescription>
              {requestStatus === 'pending'
                ? 'Your request is waiting for approval from a household admin.'
                : requestStatus === 'denied'
                  ? 'Your previous access request was declined. You can submit a new request.'
                  : 'Request access to this household. An admin must approve your request.'}
            </CardDescription>
          </CardHeader>
          <CardContent className="space-y-4">
            {accessError && <p className="text-sm text-destructive">{accessError}</p>}
            {requestStatus !== 'pending' && (
              <Button onClick={requestAccess} disabled={requestingAccess} className="w-full">
                {requestingAccess ? 'Requesting...' : 'Request access'}
              </Button>
            )}
            <Button variant="outline" className="w-full" onClick={() => router.replace('/')}>
              Back to households
            </Button>
          </CardContent>
        </Card>
      </div>
    );
  }

  return (
    <HouseholdContext.Provider value={household}>
      <HouseholdRoleContext.Provider value={role}>
        <div className="flex min-h-screen bg-background">
          {/* Desktop Sidebar */}
          <div className="hidden md:flex">
            <Sidebar household={household} />
          </div>

          {/* Mobile Sidebar */}
          <Sheet open={mobileOpen} onOpenChange={setMobileOpen}>
            <SheetContent side="left" className="p-0 w-60 border-r border-border">
              <Sidebar household={household} />
            </SheetContent>
          </Sheet>

          {/* Main content */}
          <div className="flex-1 flex flex-col min-w-0">
            <header className="sticky top-0 z-10 border-b border-border bg-background/80 backdrop-blur-sm px-4 md:px-6 py-3 flex items-center justify-between gap-3">
              <div className="flex items-center gap-3">
                <Button
                  variant="ghost"
                  size="icon"
                  className="md:hidden h-8 w-8"
                  onClick={() => setMobileOpen(true)}
                >
                  <Menu className="w-4 h-4" />
                </Button>
                <div className="md:hidden flex items-center gap-2">
                  <div className="w-6 h-6 rounded bg-primary flex items-center justify-center">
                    <Layers className="w-3.5 h-3.5 text-primary-foreground" />
                  </div>
                  <span className="font-semibold text-sm text-foreground">{household.name}</span>
                </div>
                <h2 className="hidden md:block text-sm font-medium text-muted-foreground">
                  {household.name}
                </h2>
              </div>
              <ThemeToggle />
            </header>
            <main className="flex-1 overflow-auto">{children}</main>
          </div>
        </div>
      </HouseholdRoleContext.Provider>
    </HouseholdContext.Provider>
  );
}
