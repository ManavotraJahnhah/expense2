'use client';

import { createContext, useContext } from 'react';
import type { Household } from './types';

export const HouseholdContext = createContext<Household | null>(null);
export type HouseholdRole = 'admin' | 'member';
export const HouseholdRoleContext = createContext<HouseholdRole | null>(null);

export function useHousehold(): Household {
  const ctx = useContext(HouseholdContext);
  if (!ctx) throw new Error('useHousehold must be used inside HouseholdContext.Provider');
  return ctx;
}

export function useHouseholdRole(): HouseholdRole {
  const role = useContext(HouseholdRoleContext);
  if (!role) throw new Error('useHouseholdRole must be used inside HouseholdRoleContext.Provider');
  return role;
}
